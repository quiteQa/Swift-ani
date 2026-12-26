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
import FeatureWatchTogether
import SwiftUI
import UniformTypeIdentifiers
#if canImport(UIKit)
import UIKit
#endif

/// Adaptive Episode Playback screen integrating:
/// - `EnhancedPlayerView` + Metal Anime4K enhancement + fullscreen orientation lock
/// - Multi-source `MediaFetcher` + `MediaSelectorAlgorithm` + `WebViewVideoExtractor` + `LocalHLSProxyServer`
/// - Manual source browsing, offline HTTP/HLS download queueing, and interactive captcha verification
/// - 120Hz `DanmakuCanvasView` + SQLite offline cache + live composer & manual Dandanplay ID override
/// - Episode comments tab (`EpisodeCommentsView`), OP/ED auto-skip, native screenshots, and progress sync
public struct EpisodePlaybackView: View {
    private let initialSubjectID: Int
    private let initialEpisodeID: Int
    private let initialLocalVideoURL: URL?
    private let initialLocalVideoTitle: String?
    private let container: AppContainer
    private let onOpenSubject: (Int) -> Void
    private let onOpenCommentThread: (_ commentID: String) -> Void

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.openURL) private var openURL
    @Environment(\.dismiss) private var dismiss
    @FocusState private var isDanmakuFieldFocused: Bool

    @State private var currentEpisodeID: Int
    @State private var activeLocalVideoURL: URL?
    @State private var activeLocalVideoTitle: String?
    @State private var hasSecurityScopedAccess = false
    @State private var showLocalVideoImporter = false
    @State private var subject: AniSubjectCollection?
    @State private var playerController = AniPlayerController()
    @State private var danmakuEngine = DanmakuLayoutEngine()
    @State private var danmakuCount = 0
    @State private var selectedTab: EpisodeDetailTab = .details

    @State private var showControls = true
    @State private var isGestureLocked = false
    @State private var isFullscreen = false
    @State private var isScrubbingProgress = false
    @State private var scrubPreviewSeconds: Double = 0
    @State private var showMediaSelectorSheet = false
    @State private var showSettingsSheet = false
    @State private var showEpisodeSheet = false
    @State private var showDanmakuStyleSheet = false
    @State private var showWatchTogetherSheet = false
    @State private var wasPlayingBeforeDanmakuEdit = false
    @State private var lastWatchTogetherReportSeconds: Double = 0

    @State private var danmakuDraft = ""
    @State private var danmakuColorRGB: UInt32 = 0xFFFFFF
    @State private var danmakuLocation: DanmakuLocation = .normal
    @State private var manualDandanplayEpisodeIDText = ""

    @State private var activeSources: [any MediaSource] = []
    @State private var sourceFetchStates: [String: MediaSourceFetchState] = [:]
    @State private var isFetchingSources = false
    @State private var selectedMedia: AniMediaItem?
    @State private var candidateMatches: [MediaMatch] = []
    @State private var statusBanner: String?
    @State private var hasAutoMarkedWatched = false
    @State private var lastSavedProgressSeconds: Double = 0
    @State private var pendingResumeSeconds: Double?
    @State private var hasStartedPlaybackInCurrentEpisode = false
    @State private var videoViewportSize = CGSize(width: 800, height: 450)

    @State private var danmakuSearchKeyword = ""
    @State private var danmakuSearchResults: [AniSubjectSearch] = []
    @State private var danmakuSelectedSubject: AniSubjectCollection?
    @State private var isSearchingDanmaku = false
    @State private var isLoadingDanmakuSubject = false
    @State private var danmakuSearchError: String?

    @State private var fetchTask: Task<Void, Never>?
    @State private var resolveTask: Task<Void, Never>?

    // OP/ED auto-skip
    @State private var autoSkipRuleTimesMs: [Int64] = []
    @State private var triggeredSkipRulesMs: Set<Int64> = []
    @State private var activeSkipPromptRuleMs: Int64?

    // Manual browse state inside media selector sheet
    @State private var selectorMode: MediaSelectorMode = .matched
    @State private var manualBrowseSourceID: String = ""
    @State private var manualBrowseKeyword: String = ""
    @State private var manualBrowseSubjects: [BrowsableSubject] = []
    @State private var manualBrowseSelectedSubject: BrowsableSubject?
    @State private var manualBrowseEpisodes: [AniMediaItem] = []
    @State private var isManualBrowsing = false

    // Captcha, external MKV stream & screenshot sheets
    @State private var captchaURL: URL?
    @State private var externalBTStreamURL: URL?
    #if canImport(UIKit)
    @State private var capturedScreenshot: UIImage?
    #endif

    private enum EpisodeDetailTab: String, CaseIterable {
        case details
        case comments
        case danmaku

        var title: String {
            switch self {
            case .details: AniL10n.string(forKey: "episode_details_tab_details", fallback: "Details")
            case .comments: AniL10n.string(forKey: "episode_details_tab_comments", fallback: "Comments")
            case .danmaku: AniL10n.string(forKey: "danmaku", fallback: "Danmaku")
            }
        }
    }

    private enum MediaSelectorMode: String, CaseIterable {
        case matched
        case manualBrowse

        var title: String {
            switch self {
            case .matched: AniL10n.string(forKey: "media_selector_tab_matched", fallback: "Matched")
            case .manualBrowse: AniL10n.string(forKey: "media_selector_tab_browse", fallback: "Manual Browse")
            }
        }
    }

    public init(
        subjectID: Int,
        episodeID: Int,
        container: AppContainer,
        onOpenSubject: @escaping (Int) -> Void = { _ in },
        onOpenCommentThread: @escaping (_ commentID: String) -> Void = { _ in }
    ) {
        self.initialSubjectID = subjectID
        self.initialEpisodeID = episodeID
        self.initialLocalVideoURL = nil
        self.initialLocalVideoTitle = nil
        self.container = container
        self.onOpenSubject = onOpenSubject
        self.onOpenCommentThread = onOpenCommentThread
        self._currentEpisodeID = State(initialValue: episodeID)
        self._activeLocalVideoURL = State(initialValue: nil)
        self._activeLocalVideoTitle = State(initialValue: nil)
    }

    public init(
        localVideoURL: URL,
        localVideoTitle: String,
        container: AppContainer
    ) {
        self.initialSubjectID = 0
        self.initialEpisodeID = 0
        self.initialLocalVideoURL = localVideoURL
        self.initialLocalVideoTitle = localVideoTitle
        self.container = container
        self.onOpenSubject = { _ in }
        self.onOpenCommentThread = { _ in }
        self._currentEpisodeID = State(initialValue: 0)
        self._activeLocalVideoURL = State(initialValue: localVideoURL)
        self._activeLocalVideoTitle = State(initialValue: localVideoTitle)
    }

    private var isLocalVideoMode: Bool {
        activeLocalVideoURL != nil
    }

    private var currentEpisode: AniEpisodeCollection? {
        subject?.episodes.first { Int($0.episodeId) == currentEpisodeID }
    }

    private var effectiveSubjectID: Int {
        if let id = subject?.id { return Int(id) }
        return initialSubjectID
    }

    public var body: some View {
        VStack(spacing: 0) {
            videoSurface
                .frame(maxWidth: .infinity)
                .frame(maxHeight: isFullscreen ? .infinity : nil)
                .modifier(ConditionalAspectRatioModifier(active: !isFullscreen, ratio: 16.0 / 9.0))
                .background(Color.black)

            if !isFullscreen {
                danmakuComposerBar
                Divider()
                Picker("Section", selection: $selectedTab) {
                    ForEach(EpisodeDetailTab.allCases, id: \.self) { tab in
                        Text(tab.title).tag(tab)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 8)

                ScrollView {
                    switch selectedTab {
                    case .details:
                        detailsTabContent
                    case .comments:
                        EpisodeCommentsView(
                            episodeID: currentEpisodeID,
                            container: container,
                            onOpenThread: onOpenCommentThread
                        )
                        .padding()
                    case .danmaku:
                        danmakuStatsTabContent
                    }
                }
            }
        }
        .preferredColorScheme(container.appSettingsState.snapshot.theme.alwaysDarkInEpisodePage ? .dark : nil)
        .navigationTitle(activeLocalVideoTitle ?? currentEpisode.map { "Ep. \($0.sort)" } ?? "Player")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
        .statusBarHidden(isFullscreen)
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
        .sheet(isPresented: $showDanmakuStyleSheet) {
            danmakuStyleSheet
        }
        .sheet(isPresented: $showWatchTogetherSheet) {
            WatchTogetherRoomSheetView(
                manager: container.watchTogetherManager,
                onSyncToEpisode: { subjID, epID in
                    showWatchTogetherSheet = false
                    if subjID == effectiveSubjectID {
                        switchEpisode(to: epID)
                    } else {
                        onOpenSubject(subjID)
                    }
                },
                onClose: { showWatchTogetherSheet = false }
            )
        }
        #if canImport(WebKit) && canImport(UIKit)
        .sheet(item: Binding(
            get: { captchaURL.map(IdentifiableURL.init) },
            set: { if $0 == nil { captchaURL = nil } }
        )) { item in
            WebCaptchaSheetView(
                url: item.url,
                onCompleted: { _ in
                    captchaURL = nil
                    if let selectedMedia {
                        startResolveAndPlay(selectedMedia)
                    }
                },
                onCancel: {
                    captchaURL = nil
                }
            )
        }
        #endif
        #if canImport(UIKit)
        .sheet(isPresented: Binding(
            get: { capturedScreenshot != nil },
            set: { if !$0 { capturedScreenshot = nil } }
        )) {
            if let image = capturedScreenshot {
                NavigationStack {
                    VStack(spacing: 16) {
                        Image(uiImage: image)
                            .resizable()
                            .scaledToFit()
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                            .padding()
                        ShareLink(
                            item: Image(uiImage: image),
                            preview: SharePreview("Animeko Frame", image: Image(uiImage: image))
                        ) {
                            Label("Share Screenshot", systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .navigationTitle("Screenshot")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("Close") { capturedScreenshot = nil }
                        }
                    }
                }
            }
        }
        #endif
        .fileImporter(
            isPresented: $showLocalVideoImporter,
            allowedContentTypes: [.movie, .video, .mpeg4Movie, .quickTimeMovie, .avi],
            allowsMultipleSelection: false
        ) { result in
            switch result {
            case .success(let urls):
                if let url = urls.first {
                    releaseSecurityScopedAccess()
                    activeLocalVideoURL = url
                    activeLocalVideoTitle = url.deletingPathExtension().lastPathComponent
                }
            case .failure(let error):
                statusBanner = "无法打开本地视频：\(error.localizedDescription)"
            }
        }
        .task(id: "\(currentEpisodeID)-\(activeLocalVideoURL?.absoluteString ?? "")") {
            if let localURL = activeLocalVideoURL {
                loadLocalVideoContext(
                    url: localURL,
                    title: activeLocalVideoTitle ?? localURL.deletingPathExtension().lastPathComponent
                )
            } else {
                await loadEpisodeContext()
            }
        }
        .onChange(of: playerController.currentTimeSeconds) { _, newTime in
            handlePlaybackProgressTick(seconds: newTime)
        }
        .onChange(of: playerController.playbackSpeed) { _, newSpeed in
            if container.appSettingsState.snapshot.videoScaffold.rememberPlaybackSpeed {
                Task { await container.appSettingsState.update { $0.videoScaffold.playbackSpeed = newSpeed } }
            }
        }
        .onChange(of: isDanmakuFieldFocused) { _, focused in
            guard container.appSettingsState.snapshot.videoScaffold.pauseVideoOnEditDanmaku else { return }
            if focused {
                wasPlayingBeforeDanmakuEdit = playerController.isPlaying
                if wasPlayingBeforeDanmakuEdit {
                    playerController.pause()
                }
            } else if wasPlayingBeforeDanmakuEdit {
                wasPlayingBeforeDanmakuEdit = false
                playerController.play()
            }
        }
        .onChange(of: scenePhase) { _, newPhase in
            handleScenePhaseChange(newPhase)
        }
        .onChange(of: container.watchTogetherManager.snapshot?.version) { _, _ in
            applyWatchTogetherFollowerSync()
        }
        .onChange(of: isFullscreen) { _, newValue in
            container.onSetFullscreenOrientation?(newValue)
        }
        .onDisappear {
            fetchTask?.cancel()
            resolveTask?.cancel()
            if isFullscreen {
                isFullscreen = false
                container.onSetFullscreenOrientation?(false)
            }
            playerController.stop()
            releaseSecurityScopedAccess()
        }
    }

    // MARK: - Video Surface & Controls

    private var videoSurface: some View {
        ZStack {
            #if canImport(UIKit)
            EnhancedPlayerRepresentable(
                player: playerController.player,
                enhancementMode: playerController.enhancementMode,
                aspectMode: playerController.aspectMode,
                onPlayerLayerReady: { layer in
                    playerController.attachPictureInPicture(to: layer)
                },
                onUnavailable: {
                    playerController.enhancementMode = 0
                    statusBanner = "Video enhancement disabled (fallback to native)"
                }
            )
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
                fastForwardSpeed: container.appSettingsState.snapshot.videoScaffold.fastForwardSpeed,
                currentVolume: { playerController.player.volume },
                onSingleTap: {
                    withAnimation(.easeInOut(duration: 0.2)) {
                        showControls.toggle()
                    }
                },
                onDoubleTap: {
                    playerController.togglePlayPause()
                    reportWatchTogetherIfHost()
                },
                onSeekCommit: { delta in
                    playerController.seekBy(deltaSeconds: delta)
                    danmakuEngine.clearActive()
                    reportWatchTogetherIfHost()
                },
                onVolumeSet: { newVolume in
                    playerController.setVolume(newVolume)
                },
                onFastForwardChanged: { active in
                    let ffSpeed = container.appSettingsState.snapshot.videoScaffold.fastForwardSpeed
                    if active {
                        playerController.beginTemporaryFastForward(speed: ffSpeed)
                    } else {
                        playerController.endTemporaryFastForward()
                    }
                }
            )

            if showControls {
                controlsOverlay
            }

            if let ruleMs = activeSkipPromptRuleMs, !isGestureLocked {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Button {
                            performOpEdSkip(ruleMs: ruleMs)
                        } label: {
                            Label("Skip OP/ED", systemImage: "forward.end.fill")
                                .font(.caption.bold())
                                .padding(.horizontal, 12)
                                .padding(.vertical, 8)
                                .background(.ultraThinMaterial, in: Capsule())
                        }
                        .foregroundStyle(.white)
                        .padding(.trailing, 14)
                        .padding(.bottom, showControls ? 64 : 18)
                    }
                }
            }

            if playerController.status == .buffering || playerController.status == .loading {
                ProgressView()
                    .tint(.white)
                    .padding(14)
                    .background(.ultraThinMaterial, in: Circle())
            }
        }
        .background(
            GeometryReader { proxy in
                Color.clear
                    .onAppear { videoViewportSize = proxy.size }
                    .onChange(of: proxy.size) { _, newSize in videoViewportSize = newSize }
            }
        )
    }

    private var controlsOverlay: some View {
        VStack {
            if isGestureLocked {
                HStack {
                    Button {
                        isGestureLocked = false
                    } label: {
                        Image(systemName: "lock.fill")
                            .font(.subheadline)
                            .foregroundStyle(.white)
                            .padding(8)
                            .background(.ultraThinMaterial, in: Circle())
                    }
                    Spacer()
                }
                .padding(10)

                Spacer()
            } else {
                HStack(spacing: 12) {
                    Button {
                        if isFullscreen {
                            isFullscreen = false
                        } else {
                            dismiss()
                        }
                    } label: {
                        Image(systemName: "chevron.left")
                            .font(.subheadline.weight(.semibold))
                            .padding(4)
                            .contentShape(Rectangle())
                    }
                    if let localTitle = activeLocalVideoTitle, !localTitle.isEmpty {
                        Text(localTitle)
                            .font(.caption.bold())
                            .foregroundStyle(.white)
                            .lineLimit(1)
                    } else if let ep = currentEpisode {
                        Text("Ep.\(ep.sort) \(ep.nameCn.isEmpty ? ep.name : ep.nameCn)")
                            .font(.caption.bold())
                            .foregroundStyle(.white)
                            .lineLimit(1)
                    }
                    Spacer()
                    #if canImport(UIKit)
                    if playerController.isPictureInPictureSupported {
                        Button {
                            playerController.startPictureInPicture()
                        } label: {
                            Image(systemName: "pip.enter")
                        }
                    }
                    #endif
                    if !isLocalVideoMode {
                        Button {
                            showMediaSelectorSheet = true
                        } label: {
                            Image(systemName: "antenna.radiowaves.left.and.right")
                        }
                    }
                    Button {
                        showSettingsSheet = true
                    } label: {
                        Image(systemName: "slider.horizontal.3")
                    }
                    Menu {
                        Button {
                            showLocalVideoImporter = true
                        } label: {
                            Label("打开本地视频", systemImage: "folder")
                        }
                        Button {
                            isGestureLocked = true
                        } label: {
                            Label("锁定手势", systemImage: "lock")
                        }
                        #if canImport(UIKit)
                        Button {
                            Task { await takeScreenshot() }
                        } label: {
                            Label("视频截图", systemImage: "camera")
                        }
                        #endif
                        if container.appSettingsState.snapshot.watchTogether.enabled {
                            Button {
                                showWatchTogetherSheet = true
                            } label: {
                                Label("一起看", systemImage: "person.2")
                            }
                        }
                    } label: {
                        Image(systemName: "ellipsis.circle")
                    }
                }
                .foregroundStyle(.white)
                .padding(10)
                .background(LinearGradient(colors: [.black.opacity(0.65), .clear], startPoint: .top, endPoint: .bottom))

                Spacer()

                let totalSeconds = max(playerController.durationSeconds, 1)
                let displayedSeconds = isScrubbingProgress ? scrubPreviewSeconds : playerController.currentTimeSeconds
                let progressFraction = min(max(displayedSeconds / totalSeconds, 0), 1)

                VStack(spacing: 6) {
                    GeometryReader { geo in
                        let width = max(geo.size.width, 1)
                        let thumbSize: CGFloat = isScrubbingProgress ? 14 : 11
                        let filledWidth = width * progressFraction
                        let thumbOffset = max(0, min(filledWidth - thumbSize / 2, width - thumbSize))

                        ZStack(alignment: .leading) {
                            Capsule()
                                .fill(Color.white.opacity(0.3))
                                .frame(height: 3.5)
                            Capsule()
                                .fill(Color.accentColor)
                                .frame(width: filledWidth, height: 3.5)
                            Circle()
                                .fill(Color.white)
                                .frame(width: thumbSize, height: thumbSize)
                                .shadow(color: .black.opacity(0.35), radius: 1.5)
                                .offset(x: thumbOffset)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { value in
                                    isScrubbingProgress = true
                                    let ratio = min(max(value.location.x / width, 0), 1)
                                    scrubPreviewSeconds = ratio * totalSeconds
                                }
                                .onEnded { value in
                                    let ratio = min(max(value.location.x / width, 0), 1)
                                    let target = ratio * totalSeconds
                                    playerController.seek(toSeconds: target)
                                    danmakuEngine.clearActive()
                                    reportWatchTogetherIfHost()
                                    isScrubbingProgress = false
                                }
                        )
                    }
                    .frame(height: 22)

                    HStack(spacing: 14) {
                        Button {
                            playerController.togglePlayPause()
                            reportWatchTogetherIfHost()
                        } label: {
                            Image(systemName: playerController.isPlaying ? "pause.fill" : "play.fill")
                        }

                        Text("\(formatTime(displayedSeconds)) / \(formatTime(playerController.durationSeconds))")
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
                            Text(AniL10n.string(forKey: "episodes", fallback: "Episodes"))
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

    // MARK: - Composer & Detail Tabs

    private var danmakuComposerBar: some View {
        HStack(spacing: 8) {
            Button {
                showDanmakuStyleSheet = true
            } label: {
                Circle()
                    .fill(Color(argb: 0xFF000000 | danmakuColorRGB))
                    .frame(width: 22, height: 22)
                    .overlay(Circle().stroke(Color.secondary.opacity(0.5), lineWidth: 1))
            }
            .buttonStyle(.plain)

            TextField(AniL10n.string(forKey: "send_danmaku", fallback: "Send danmaku..."), text: $danmakuDraft)
                .textFieldStyle(.roundedBorder)
                .focused($isDanmakuFieldFocused)
            Button {
                isDanmakuFieldFocused = false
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

    private var danmakuStyleSheet: some View {
        let colorOptions: [UInt32] = [
            0xFFFFFF, 0xFE0302, 0xFF7204, 0xFFAA02,
            0xFFD302, 0x00CD00, 0x4266BE, 0xCC0273,
        ]
        return NavigationStack {
            Form {
                Section(AniL10n.string(forKey: "danmaku_send_style_location", fallback: "Position")) {
                    Picker("Position", selection: $danmakuLocation) {
                        Text("Scroll").tag(DanmakuLocation.normal)
                        Text("Top").tag(DanmakuLocation.top)
                        Text("Bottom").tag(DanmakuLocation.bottom)
                    }
                    .pickerStyle(.segmented)
                }
                Section(AniL10n.string(forKey: "danmaku_send_style_color", fallback: "Color")) {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 40))], spacing: 12) {
                        ForEach(colorOptions, id: \.self) { rgb in
                            Button {
                                danmakuColorRGB = rgb
                            } label: {
                                Circle()
                                    .fill(Color(argb: 0xFF000000 | rgb))
                                    .frame(width: 34, height: 34)
                                    .overlay(Circle().stroke(Color.secondary.opacity(0.4), lineWidth: 1))
                                    .overlay {
                                        if danmakuColorRGB == rgb {
                                            Image(systemName: "checkmark")
                                                .font(.caption.bold())
                                                .foregroundStyle(rgb == 0xFFFFFF || rgb == 0xFFD302 ? .black : .white)
                                        }
                                    }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.vertical, 6)
                }
            }
            .navigationTitle(AniL10n.string(forKey: "danmaku_send_style", fallback: "Danmaku Style"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(AniL10n.string(forKey: "settings_media_source_done", fallback: "Done")) {
                        showDanmakuStyleSheet = false
                    }
                }
            }
        }
        .presentationDetents([.medium])
    }

    private var detailsTabContent: some View {
        VStack(alignment: .leading, spacing: 16) {
            if let statusBanner {
                VStack(alignment: .leading, spacing: 8) {
                    HStack(spacing: 8) {
                        Text(statusBanner)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                        Spacer()
                        #if canImport(WebKit) && canImport(UIKit)
                        if let selectedMedia, case .webVideo(let urlStr, _, nil) = selectedMedia.download,
                           let pageURL = URL(string: urlStr) {
                            Button("Verify") {
                                captchaURL = pageURL
                            }
                            .font(.caption.bold())
                            .buttonStyle(.bordered)
                        }
                        #endif
                    }
                    if let externalURL = externalBTStreamURL {
                        HStack(spacing: 8) {
                            if let infuse = ExternalVideoPlayerLinks.infuseURL(for: externalURL) {
                                Button("Infuse 播放") { openURL(infuse) }
                                    .font(.caption.bold())
                                    .buttonStyle(.borderedProminent)
                            }
                            if let vlc = ExternalVideoPlayerLinks.vlcURL(for: externalURL) {
                                Button("VLC 播放") { openURL(vlc) }
                                    .font(.caption.bold())
                                    .buttonStyle(.bordered)
                            }
                        }
                    }
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.secondary.opacity(0.1), in: RoundedRectangle(cornerRadius: 10))
            }

            if isLocalVideoMode, let localURL = activeLocalVideoURL {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(activeLocalVideoTitle ?? localURL.deletingPathExtension().lastPathComponent)
                            .font(.headline)
                        Text(localURL.lastPathComponent)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button("切换文件") {
                        showLocalVideoImporter = true
                    }
                    .buttonStyle(.bordered)
                }
            } else if let subject {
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
                    Button(AniL10n.string(forKey: "subject_details", fallback: "Subject Info")) {
                        onOpenSubject(Int(subject.id))
                    }
                    .buttonStyle(.bordered)
                }

                // Media source summary banner
                Button {
                    showMediaSelectorSheet = true
                } label: {
                    HStack {
                        if isFetchingSources && selectedMedia == nil {
                            ProgressView()
                                .controlSize(.small)
                        } else {
                            Image(systemName: selectedMedia?.kind == .localCache ? "arrow.down.circle.fill" : "play.tv")
                        }
                        VStack(alignment: .leading, spacing: 2) {
                            Text(selectedMedia?.properties.alliance ?? (isFetchingSources ? "Searching media sources..." : "Select Media Source"))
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
                let main = subject.episodes.filter { $0.type == .main }
                let strip = main.isEmpty ? subject.episodes : main
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(strip, id: \.episodeId) { ep in
                            let isCurrent = Int(ep.episodeId) == currentEpisodeID
                            Button {
                                switchEpisode(to: Int(ep.episodeId))
                            } label: {
                                Text(ep.sort)
                                    .font(.subheadline.weight(isCurrent ? .bold : .regular))
                                    .padding(.horizontal, 6)
                                    .frame(minWidth: 38, minHeight: 34)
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
        VStack(alignment: .leading, spacing: 14) {
            LabeledContent("Loaded Danmaku", value: "\(danmakuCount)")
            LabeledContent("Time Shift", value: "\(danmakuEngine.timeShiftMillis / 1000)s")
            LabeledContent("Playback Speed", value: String(format: "%.2fx", playerController.playbackSpeed))
            if let bitrate = playerController.stats.observedBitrateKbps {
                LabeledContent("Observed Bitrate", value: String(format: "%.0f kbps", bitrate))
            }
            LabeledContent("Dropped Frames", value: "\(playerController.stats.droppedVideoFrames)")

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("Manual Dandanplay Match")
                    .font(.subheadline.bold())
                HStack {
                    TextField("Dandanplay Episode ID", text: $manualDandanplayEpisodeIDText)
                        .textFieldStyle(.roundedBorder)
                    Button("Load") {
                        Task { await loadDanmaku(overrideDandanplayEpisodeID: Int64(manualDandanplayEpisodeIDText)) }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(Int64(manualDandanplayEpisodeIDText) == nil)
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                Text("Search Anime & Episode Danmaku")
                    .font(.subheadline.bold())
                HStack {
                    TextField("Search anime title...", text: $danmakuSearchKeyword)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { Task { await searchDanmakuSubjects() } }
                    Button("Search") {
                        Task { await searchDanmakuSubjects() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(danmakuSearchKeyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isSearchingDanmaku)
                }

                if isSearchingDanmaku || isLoadingDanmakuSubject {
                    ProgressView()
                        .controlSize(.small)
                }

                if let danmakuSearchError {
                    Text(danmakuSearchError)
                        .font(.caption)
                        .foregroundStyle(.red)
                }

                if let selectedSub = danmakuSelectedSubject {
                    VStack(alignment: .leading, spacing: 6) {
                        Button("← Back to Search Results") {
                            danmakuSelectedSubject = nil
                        }
                        .font(.caption.bold())

                        Text(selectedSub.nameCn.isEmpty ? selectedSub.name : selectedSub.nameCn)
                            .font(.subheadline.weight(.semibold))

                        ForEach(selectedSub.episodes, id: \.episodeId) { ep in
                            Button {
                                Task {
                                    await loadDanmaku(
                                        overrideDandanplayEpisodeID: nil,
                                        overrideEpisodeID: ep.episodeId,
                                        overrideSubjectID: ep.subjectId
                                    )
                                }
                            } label: {
                                HStack {
                                    Text("Ep. \(ep.sort)")
                                        .font(.caption.bold())
                                    Text(ep.nameCn.isEmpty ? ep.name : ep.nameCn)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    Spacer()
                                    Image(systemName: "captions.bubble")
                                        .font(.caption)
                                }
                                .padding(.vertical, 6)
                                .padding(.horizontal, 10)
                                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } else if !danmakuSearchResults.isEmpty {
                    ForEach(danmakuSearchResults, id: \.id) { item in
                        Button {
                            Task { await selectDanmakuSubject(id: item.id) }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(item.nameCn.isEmpty ? item.name : item.nameCn)
                                        .font(.subheadline.weight(.medium))
                                        .lineLimit(1)
                                    if !item.nameCn.isEmpty && item.name != item.nameCn {
                                        Text(item.name)
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                            .lineLimit(1)
                                    }
                                }
                                Spacer()
                                Image(systemName: "chevron.right")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .padding(.vertical, 6)
                            .padding(.horizontal, 10)
                            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 8))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding()
    }

    // MARK: - Media Selector & Manual Browse Sheet

    private var mediaSelectorSheet: some View {
        NavigationStack {
            VStack(spacing: 0) {
                Picker("Mode", selection: $selectorMode) {
                    ForEach(MediaSelectorMode.allCases, id: \.self) { mode in
                        Text(mode.title).tag(mode)
                    }
                }
                .pickerStyle(.segmented)
                .padding(.horizontal)
                .padding(.vertical, 8)

                if selectorMode == .matched {
                    matchedSourcesList
                } else {
                    manualBrowseView
                }
            }
            .navigationTitle("Select Source")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { showMediaSelectorSheet = false }
                }
                ToolbarItem(placement: .primaryAction) {
                    Button {
                        startMediaFetch(autoSelect: false)
                    } label: {
                        Image(systemName: "arrow.clockwise")
                    }
                }
            }
        }
    }

    private var matchedSourcesList: some View {
        List {
            if isFetchingSources {
                HStack(spacing: 10) {
                    ProgressView()
                    Text("Fetching from \(activeSources.count) sources...")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            if candidateMatches.isEmpty && !isFetchingSources {
                ContentUnavailableView(
                    "No Matching Sources",
                    systemImage: "antenna.radiowaves.left.and.right.slash"
                )
            } else {
                ForEach(candidateMatches, id: \.media.mediaId) { match in
                    HStack(spacing: 10) {
                        Button {
                            rememberAndPlay(match.media)
                            if container.appSettingsState.snapshot.videoScaffold.hideSelectorOnSelect {
                                showMediaSelectorSheet = false
                            }
                        } label: {
                            HStack {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 6) {
                                        if match.media.kind == .localCache {
                                            Image(systemName: "arrow.down.circle.fill")
                                                .foregroundStyle(.green)
                                        }
                                        Text(match.media.originalTitle)
                                            .font(.subheadline.weight(.medium))
                                            .lineLimit(2)
                                    }
                                    Text("\(match.media.properties.alliance) · Tier \(match.media.tier) · \(match.kind == .exact ? "Exact" : "Fuzzy")")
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

                        if case .httpStreaming(let urlStr, let headers) = match.media.download,
                           let url = URL(string: urlStr) {
                            Button {
                                enqueueOfflineDownload(url: url, headers: headers)
                            } label: {
                                Image(systemName: "arrow.down.circle")
                            }
                            .buttonStyle(.borderless)
                        }
                    }
                }
            }

            if !sourceFetchStates.isEmpty {
                Section("Source Status") {
                    ForEach(activeSources, id: \.mediaSourceId) { src in
                        HStack {
                            Text(src.displayName)
                                .font(.caption)
                            Spacer()
                            Text(statusLabel(for: sourceFetchStates[src.mediaSourceId]))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            }
        }
    }

    private var manualBrowseView: some View {
        let browsableSources = activeSources.filter(\.supportsBrowsing)
        return VStack(spacing: 0) {
            VStack(spacing: 8) {
                if !browsableSources.isEmpty {
                    Picker("Source", selection: $manualBrowseSourceID) {
                        ForEach(browsableSources, id: \.mediaSourceId) { src in
                            Text(src.displayName).tag(src.mediaSourceId)
                        }
                    }
                    .pickerStyle(.menu)
                }
                HStack {
                    TextField("Search anime title...", text: $manualBrowseKeyword)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { Task { await runManualBrowseSearch() } }
                    Button("Search") {
                        Task { await runManualBrowseSearch() }
                    }
                    .buttonStyle(.borderedProminent)
                    .disabled(manualBrowseKeyword.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isManualBrowsing)
                }
            }
            .padding()

            List {
                if isManualBrowsing {
                    ProgressView().frame(maxWidth: .infinity)
                } else if let selectedSub = manualBrowseSelectedSubject {
                    Section {
                        Button("← Back to Search Results") {
                            manualBrowseSelectedSubject = nil
                            manualBrowseEpisodes = []
                        }
                        ForEach(manualBrowseEpisodes, id: \.mediaId) { item in
                            HStack {
                                Button {
                                    rememberAndPlay(item)
                                    if container.appSettingsState.snapshot.videoScaffold.hideSelectorOnSelect {
                                        showMediaSelectorSheet = false
                                    }
                                } label: {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.properties.episodeName.isEmpty ? item.originalTitle : item.properties.episodeName)
                                            .font(.subheadline)
                                        Text(item.properties.alliance)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                .buttonStyle(.plain)
                                Spacer()
                                if case .httpStreaming(let urlStr, let headers) = item.download,
                                   let url = URL(string: urlStr) {
                                    Button {
                                        enqueueOfflineDownload(url: url, headers: headers)
                                    } label: {
                                        Image(systemName: "arrow.down.circle")
                                    }
                                    .buttonStyle(.borderless)
                                }
                            }
                        }
                    } header: {
                        Text(selectedSub.name)
                    }
                } else {
                    ForEach(manualBrowseSubjects) { candidate in
                        Button {
                            Task { await openManualBrowseSubject(candidate) }
                        } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(candidate.name)
                                    .font(.subheadline.weight(.medium))
                                Text(candidate.url)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .onAppear {
            if manualBrowseSourceID.isEmpty, let first = browsableSources.first {
                manualBrowseSourceID = first.mediaSourceId
            }
            if manualBrowseKeyword.isEmpty, let subj = subject {
                manualBrowseKeyword = subj.nameCn.isEmpty ? subj.name : subj.nameCn
            }
        }
    }

    // MARK: - Settings & Episode Sheets

    private var playerSettingsSheet: some View {
        NavigationStack {
            Form {
                Section("Playback") {
                    let minSpeed = Double(container.appSettingsState.snapshot.videoScaffold.minPlaybackSpeed)
                    let maxSpeed = max(minSpeed + 0.25, Double(container.appSettingsState.snapshot.videoScaffold.maxPlaybackSpeed))
                    HStack {
                        Text("Speed")
                        Spacer()
                        Text(String(format: "%.2fx", playerController.playbackSpeed))
                    }
                    Slider(value: $playerController.playbackSpeed, in: Float(minSpeed)...Float(maxSpeed), step: 0.25)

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

                if !playerController.audioTracks.isEmpty || !playerController.subtitleTracks.isEmpty {
                    Section("Tracks") {
                        ForEach(playerController.audioTracks) { track in
                            Button {
                                Task { await playerController.selectAudioTrack(id: track.id) }
                            } label: {
                                HStack {
                                    Text("Audio: \(track.displayName)")
                                    Spacer()
                                    if track.isSelected { Image(systemName: "checkmark") }
                                }
                            }
                        }
                        ForEach(playerController.subtitleTracks) { track in
                            Button {
                                Task { await playerController.selectSubtitleTrack(id: track.id) }
                            } label: {
                                HStack {
                                    Text("Sub: \(track.displayName)")
                                    Spacer()
                                    if track.isSelected { Image(systemName: "checkmark") }
                                }
                            }
                        }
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

    // MARK: - Data Loading, Media Fetching & Stream Resolution

    private func loadLocalVideoContext(url: URL, title: String) {
        fetchTask?.cancel()
        resolveTask?.cancel()
        hasAutoMarkedWatched = false
        lastSavedProgressSeconds = 0
        hasStartedPlaybackInCurrentEpisode = false
        selectedMedia = nil
        candidateMatches = []
        triggeredSkipRulesMs = []
        activeSkipPromptRuleMs = nil
        statusBanner = nil

        releaseSecurityScopedAccess()
        hasSecurityScopedAccess = url.startAccessingSecurityScopedResource()

        let settings = container.appSettingsState.snapshot
        danmakuEngine.config = settings.danmaku
        danmakuEngine.updateRegexFilters(settings.danmakuRegexFilters)
        playerController.playbackSpeed = settings.videoScaffold.playbackSpeed
        playerController.enhancementMode = settings.videoScaffold.videoEnhancementDefaultMode.rawValue
        playerController.updateNowPlayingMetadata(title: title, subtitle: url.lastPathComponent)
        playerController.onPlaybackEnded = nil
        playerController.onPlaybackError = { errorMsg in
            statusBanner = "Playback error: \(errorMsg)"
        }
        playerController.load(url: url, resumeAtSeconds: nil)
    }

    private func releaseSecurityScopedAccess() {
        if hasSecurityScopedAccess, let url = activeLocalVideoURL {
            url.stopAccessingSecurityScopedResource()
        }
        hasSecurityScopedAccess = false
    }

    private func loadEpisodeContext() async {
        fetchTask?.cancel()
        resolveTask?.cancel()
        hasAutoMarkedWatched = false
        lastSavedProgressSeconds = 0
        hasStartedPlaybackInCurrentEpisode = false
        selectedMedia = nil
        candidateMatches = []
        triggeredSkipRulesMs = []
        activeSkipPromptRuleMs = nil
        statusBanner = nil

        let settings = container.appSettingsState.snapshot
        danmakuEngine.config = settings.danmaku
        danmakuEngine.updateRegexFilters(settings.danmakuRegexFilters)
        playerController.playbackSpeed = settings.videoScaffold.playbackSpeed
        playerController.enhancementMode = settings.videoScaffold.videoEnhancementDefaultMode.rawValue

        if let saved = try? await container.playbackHistoryRepository.record(forEpisodeID: Int64(currentEpisodeID)) {
            let posSec = Double(saved.positionMillis) / 1000.0
            let durSec = Double(saved.durationMillis ?? 0) / 1000.0
            if posSec > 5 && (durSec == 0 || posSec < durSec * 0.95) {
                pendingResumeSeconds = posSec
            } else {
                pendingResumeSeconds = nil
            }
        } else {
            pendingResumeSeconds = nil
        }

        if initialSubjectID > 0 && subject == nil {
            subject = try? await container.api.subjects.getSubject(subjectId: Int64(initialSubjectID))
        }

        if let subject {
            let subjTitle = subject.nameCn.isEmpty ? subject.name : subject.nameCn
            let epSubtitle = currentEpisode.map { "Ep. \($0.sort) \($0.nameCn.isEmpty ? $0.name : $0.nameCn)" }
            playerController.updateNowPlayingMetadata(title: subjTitle, subtitle: epSubtitle)
        }

        async let danmakuLoad: Void = loadDanmaku(overrideDandanplayEpisodeID: nil)
        async let skipRulesTask = try? container.api.episodes.getAutoSkipRules(episodeId: Int64(currentEpisodeID))

        // Ensure default subscriptions are synced before querying media sources
        await container.mediaSourceManager.syncAllSubscriptions(force: false)
        activeSources = await container.mediaSourceManager.activeMediaSources()

        await danmakuLoad
        if let skipResponse = await skipRulesTask {
            autoSkipRuleTimesMs = skipResponse.rules.map(\.timeMs).sorted()
        } else {
            autoSkipRuleTimesMs = []
        }

        playerController.onPlaybackEnded = {
            let currentSettings = container.appSettingsState.snapshot
            guard currentSettings.videoScaffold.autoPlayNext, let episodes = subject?.episodes,
                  let idx = episodes.firstIndex(where: { Int($0.episodeId) == currentEpisodeID }),
                  idx + 1 < episodes.count else {
                return
            }
            switchEpisode(to: Int(episodes[idx + 1].episodeId))
        }

        playerController.onPlaybackError = { errorMsg in
            statusBanner = "Playback error: \(errorMsg)"
            if container.appSettingsState.snapshot.videoScaffold.autoSwitchMediaOnPlayerError {
                trySwitchToNextCandidate()
            }
        }

        startMediaFetch(autoSelect: true)
    }

    private func startMediaFetch(autoSelect: Bool) {
        fetchTask?.cancel()
        guard let ep = currentEpisode else { return }

        var names: [String] = []
        if let cn = subject?.nameCn, !cn.isEmpty { names.append(cn) }
        if let raw = subject?.name, !raw.isEmpty, !names.contains(raw) { names.append(raw) }
        guard !names.isEmpty else { return }

        let request = MediaFetchRequest(
            subjectId: effectiveSubjectID,
            subjectNames: names,
            episodeSort: ep.sort,
            episodeEp: ep.ep,
            episodeName: ep.nameCn.isEmpty ? ep.name : ep.nameCn
        )

        let settings = container.appSettingsState.snapshot.mediaSelector
        let enableBT = container.appSettingsState.snapshot.bitTorrent.enabled
        let sourcesSnapshot = activeSources
        let subjectIDInt64 = Int64(effectiveSubjectID)

        fetchTask = Task {
            isFetchingSources = true
            let rememberedID = try? await container.preferredWebMediaSourceRepository.preferredSourceID(forSubjectID: subjectIDInt64)
            let prefs = MediaSelectionPreferences(
                preferredKind: MediaSourceKind(rawValue: settings.preferredSourceKind) ?? .web,
                preferredSourceID: rememberedID,
                preferredAlliance: settings.preferredAlliance,
                preferredResolution: settings.preferredResolution,
                preferredSubtitleLanguage: settings.preferredSubtitleLanguage
            )
            let fetcher = MediaFetcher(sources: sourcesSnapshot, enableBitTorrentSources: enableBT)
            let startTime = Date()
            var didAutoSelect = !autoSelect

            for await snapshot in await fetcher.fetchStream(query: request) {
                guard !Task.isCancelled else { return }
                sourceFetchStates = snapshot.statesBySourceID
                let ranked = MediaSelectorAlgorithm.filterAndSort(
                    matches: snapshot.cumulativeMatches,
                    request: request,
                    preferences: prefs,
                    includeUnmatched: false
                )
                candidateMatches = ranked

                if !didAutoSelect, selectedMedia == nil {
                    let elapsed = Date().timeIntervalSince(startTime)
                    if let chosen = MediaSelectorAlgorithm.selectAutomatically(
                        rankedMatches: ranked,
                        rememberedWebSourceID: rememberedID,
                        elapsedSeconds: elapsed,
                        fetchCompleted: snapshot.hasCompleted
                    ) {
                        didAutoSelect = true
                        startResolveAndPlay(chosen.media)
                    }
                }

                if snapshot.hasCompleted {
                    isFetchingSources = false
                    if candidateMatches.isEmpty {
                        statusBanner = "暂无匹配源"
                    }
                }
            }
            isFetchingSources = false
        }
    }

    private func rememberAndPlay(_ media: AniMediaItem) {
        if media.kind == .web, effectiveSubjectID > 0 {
            let sid = Int64(effectiveSubjectID)
            let sourceID = media.mediaSourceId
            Task {
                try? await container.preferredWebMediaSourceRepository.setPreferredSourceID(sourceID, forSubjectID: sid)
            }
        }
        startResolveAndPlay(media)
    }

    private func startResolveAndPlay(_ media: AniMediaItem) {
        resolveTask?.cancel()
        selectedMedia = media
        statusBanner = "Preparing \(media.properties.alliance)..."

        let resumeAt = (hasStartedPlaybackInCurrentEpisode && playerController.currentTimeSeconds > 1) ? playerController.currentTimeSeconds : pendingResumeSeconds
        let currentSources = activeSources
        let hlsMode = container.appSettingsState.snapshot.videoScaffold.hlsAdFilteringMode

        resolveTask = Task {
            do {
                switch media.download {
                case .localFile(let path, _, _):
                    statusBanner = "Playing offline cache"
                    hasStartedPlaybackInCurrentEpisode = true
                    playerController.load(url: URL(fileURLWithPath: path), resumeAtSeconds: resumeAt)

                case .httpStreaming(let urlStr, let headers):
                    guard let streamURL = URL(string: urlStr) else {
                        throw WebVideoExtractionError.invalidURL(urlStr)
                    }
                    let (finalURL, removedAds) = await preparePlayableURL(
                        url: streamURL,
                        headers: headers,
                        mediaTags: media.tags,
                        hlsMode: hlsMode
                    )
                    guard !Task.isCancelled else { return }
                    statusBanner = removedAds > 0 ? "Filtered \(removedAds) HLS ad segments" : nil
                    hasStartedPlaybackInCurrentEpisode = true
                    playerController.load(url: finalURL, headers: headers, resumeAtSeconds: resumeAt)

                case .webVideo(let urlStr, let headers, let apiParams):
                    if let apiParams, let token = apiParams["ep"] ?? Optional(urlStr),
                       let jsonSource = currentSources.first(where: { $0.mediaSourceId == media.mediaSourceId }) as? JsonApiMediaSource {
                        statusBanner = "Resolving JSON API stream..."
                        let resolvedStr = try await jsonSource.resolvePlayURL(token: token, preferredChannel: apiParams["channel"])
                        guard let streamURL = URL(string: resolvedStr) else {
                            throw WebVideoExtractionError.invalidURL(resolvedStr)
                        }
                        let (finalURL, removedAds) = await preparePlayableURL(
                            url: streamURL,
                            headers: headers,
                            mediaTags: media.tags,
                            hlsMode: hlsMode
                        )
                        guard !Task.isCancelled else { return }
                        statusBanner = removedAds > 0 ? "Filtered \(removedAds) HLS ad segments" : nil
                        hasStartedPlaybackInCurrentEpisode = true
                        playerController.load(url: finalURL, headers: headers, resumeAtSeconds: resumeAt)
                    } else {
                        #if canImport(WebKit) && canImport(UIKit)
                        guard let pageURL = URL(string: urlStr) else {
                            throw WebVideoExtractionError.invalidURL(urlStr)
                        }
                        statusBanner = "Extracting stream from web page..."
                        let extractor = WebViewVideoExtractor()
                        let extracted = try await extractor.extract(pageURL: pageURL, headers: headers)
                        let (finalURL, removedAds) = await preparePlayableURL(
                            url: extracted.streamURL,
                            headers: extracted.headers,
                            mediaTags: media.tags,
                            hlsMode: hlsMode
                        )
                        guard !Task.isCancelled else { return }
                        statusBanner = removedAds > 0 ? "Filtered \(removedAds) HLS ad segments" : nil
                        hasStartedPlaybackInCurrentEpisode = true
                        playerController.load(url: finalURL, headers: extracted.headers, resumeAtSeconds: resumeAt)
                        #else
                        statusBanner = "Web stream extraction requires iOS WebKit"
                        #endif
                    }

                case .magnetLink, .httpTorrentFile:
                    externalBTStreamURL = nil
                    let btSettings = container.appSettingsState.snapshot.bitTorrent

                    // Scheme C: Prefer PikPak cloud HLS/MP4 streaming when signed in
                    if btSettings.preferCloudPlayback,
                       let tokens = try? await container.credentialsManager.loadPikPakTokens(account: btSettings.pikpakEmail),
                       !tokens.refreshToken.isEmpty {
                        statusBanner = "正在提交 PikPak 云端秒离并解析直链..."
                        if await container.pikpakClient.currentTokens() == nil {
                            await container.pikpakClient.setTokens(tokens)
                        }
                        do {
                            let resolved = try await container.pikpakClient.resolveMagnetStream(
                                magnetURI: media.download.uri,
                                name: media.originalTitle
                            )
                            guard !Task.isCancelled else { return }
                            statusBanner = "PikPak 云端直连：\(resolved.fileName)"
                            hasStartedPlaybackInCurrentEpisode = true
                            playerController.load(url: resolved.streamURL, resumeAtSeconds: resumeAt)
                            return
                        } catch {
                            guard !Task.isCancelled else { return }
                            statusBanner = "PikPak 云播失败（\(error.localizedDescription)），尝试本地/远程方案..."
                        }
                    }

                    // Scheme C: Optional qBittorrent NAS handoff
                    if btSettings.qbtEnabled && !btSettings.qbtServerURL.isEmpty {
                        let qbtPassword = (try? await container.credentialsManager.loadQBittorrentPassword(
                            serverURL: btSettings.qbtServerURL,
                            username: btSettings.qbtUsername
                        )) ?? ""
                        await container.qbtClient.configure(
                            baseURL: btSettings.qbtServerURL,
                            username: btSettings.qbtUsername,
                            password: qbtPassword,
                            streamBaseURL: btSettings.qbtStreamBaseURL
                        )
                        try? await container.qbtClient.addTorrent(magnetOrURL: media.download.uri)
                    }

                    // Scheme A: Local Pure-Swift P2P Engine + Local HTTP Range Streaming Proxy
                    statusBanner = "正在启动本地 P2P BT 引擎（已开启防断连保活）..."
                    let session = try await container.torrentEngine.startTorrent(
                        source: media.download,
                        displayName: media.originalTitle,
                        maxConnections: btSettings.maxConnections
                    )
                    guard !Task.isCancelled else { return }
                    if let streamStr = session.streamURLString, let streamURL = URL(string: streamStr) {
                        if session.isNativeAVPlayerPlayable {
                            statusBanner = "本地 BT 顺序边下边播（节点 \(session.connectedPeers)）"
                            hasStartedPlaybackInCurrentEpisode = true
                            playerController.load(url: streamURL, resumeAtSeconds: resumeAt)
                        } else {
                            externalBTStreamURL = streamURL
                            statusBanner = "检测到 MKV 容器（\(session.primaryFileName)）：可在下方用 Infuse/VLC 边下边播，或在设置中登录 PikPak 实现内置转码秒播"
                        }
                    } else if let err = session.lastError {
                        statusBanner = err
                    } else {
                        statusBanner = "本地 BT 任务已加入「下载」页（节点 \(session.connectedPeers)）"
                    }
                }
            } catch is CancellationError {
                return
            } catch let error as WebVideoExtractionError {
                if case .captchaRequired(let challengeURL) = error {
                    captchaURL = challengeURL
                    statusBanner = "需要完成人机验证"
                    return
                }
                statusBanner = "Stream extraction failed: \(error.localizedDescription)"
                if container.appSettingsState.snapshot.videoScaffold.autoSwitchMediaOnPlayerError {
                    trySwitchToNextCandidate()
                }
            } catch {
                statusBanner = "Stream extraction failed: \(error.localizedDescription)"
                if container.appSettingsState.snapshot.videoScaffold.autoSwitchMediaOnPlayerError {
                    trySwitchToNextCandidate()
                }
            }
        }
    }

    private func preparePlayableURL(
        url: URL,
        headers: [String: String],
        mediaTags: Set<String>,
        hlsMode: HlsAdFilteringMode
    ) async -> (URL, Int) {
        let isHLS = url.pathExtension.lowercased() == "m3u8" || url.absoluteString.lowercased().contains(".m3u8")
        let shouldFilter: Bool
        switch hlsMode {
        case .off: shouldFilter = false
        case .all: shouldFilter = isHLS
        case .smart: shouldFilter = isHLS && (mediaTags.contains("hls-ads") || mediaTags.contains("ad-filter"))
        }
        guard shouldFilter else { return (url, 0) }

        var req = URLRequest(url: url)
        for (k, v) in headers { req.setValue(v, forHTTPHeaderField: k) }
        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let manifest = String(data: data, encoding: .utf8) else {
            return (url, 0)
        }
        let (rewritten, removed) = HLSManifestFilter.filterPlaylist(manifest: manifest, baseURL: url, filterAds: true)
        guard removed > 0,
              let localURL = try? await container.hlsProxyServer.registerPlaylist(content: rewritten) else {
            return (url, 0)
        }
        return (localURL, removed)
    }

    private func trySwitchToNextCandidate() {
        guard let currentID = selectedMedia?.mediaId,
              let idx = candidateMatches.firstIndex(where: { $0.media.mediaId == currentID }),
              idx + 1 < candidateMatches.count else {
            return
        }
        let next = candidateMatches[idx + 1].media
        startResolveAndPlay(next)
    }

    // MARK: - Manual Browse & Offline Download

    private func runManualBrowseSearch() async {
        guard let source = activeSources.first(where: { $0.mediaSourceId == manualBrowseSourceID }) else { return }
        isManualBrowsing = true
        manualBrowseSelectedSubject = nil
        manualBrowseEpisodes = []
        defer { isManualBrowsing = false }
        manualBrowseSubjects = (try? await source.searchSubjects(keyword: manualBrowseKeyword)) ?? []
    }

    private func openManualBrowseSubject(_ candidate: BrowsableSubject) async {
        guard let source = activeSources.first(where: { $0.mediaSourceId == candidate.mediaSourceId }) else { return }
        isManualBrowsing = true
        manualBrowseSelectedSubject = candidate
        defer { isManualBrowsing = false }
        manualBrowseEpisodes = (try? await source.browseSubject(candidate)) ?? []
    }

    private func enqueueOfflineDownload(url: URL, headers: [String: String]) {
        let epSort = currentEpisode?.sort ?? "0"
        let downloadID = "sub\(effectiveSubjectID)_ep\(epSort)_\(UUID().uuidString.prefix(6))"
        Task {
            _ = try? await container.downloadManager.enqueueDownload(
                downloadID: downloadID,
                url: url,
                headers: headers
            )
            statusBanner = "Added to offline downloads"
        }
    }

    // MARK: - Danmaku, OP/ED Skip, Screenshot, Progress

    private func loadDanmaku(
        overrideDandanplayEpisodeID: Int64?,
        overrideEpisodeID: Int64? = nil,
        overrideSubjectID: Int64? = nil
    ) async {
        let loader = DanmakuLoader(api: container.api, cacheRepository: container.danmakuCacheRepository)
        let danmakuItems = await loader.fetchEpisodeDanmaku(
            episodeID: overrideEpisodeID ?? Int64(currentEpisodeID),
            subjectID: overrideSubjectID ?? Int64(effectiveSubjectID),
            dandanplayEpisodeIDOverride: overrideDandanplayEpisodeID,
            applyNoiseFilter: container.appSettingsState.snapshot.danmaku.useServerFilteredPool
        )
        danmakuCount = danmakuItems.count
        danmakuEngine.setTimeline(danmakuItems, currentPlayTimeMs: playerController.currentTimeMillis, preserveActive: false)
    }

    private func searchDanmakuSubjects() async {
        let trimmed = danmakuSearchKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        isSearchingDanmaku = true
        danmakuSearchError = nil
        danmakuSelectedSubject = nil
        defer { isSearchingDanmaku = false }
        do {
            let res = try await container.api.subjects.searchSubjects(q: trimmed, offset: 0, limit: 10)
            danmakuSearchResults = res.items
            if res.items.isEmpty {
                danmakuSearchError = "未找到匹配番剧"
            }
        } catch {
            danmakuSearchError = error.localizedDescription
        }
    }

    private func selectDanmakuSubject(id: Int64) async {
        isLoadingDanmakuSubject = true
        danmakuSearchError = nil
        defer { isLoadingDanmakuSubject = false }
        do {
            danmakuSelectedSubject = try await container.api.subjects.getSubject(subjectId: id)
        } catch {
            danmakuSearchError = error.localizedDescription
        }
    }

    private func switchEpisode(to episodeID: Int) {
        playerController.stop()
        releaseSecurityScopedAccess()
        activeLocalVideoURL = nil
        activeLocalVideoTitle = nil
        currentEpisodeID = episodeID
    }

    private func sendDanmaku() async {
        let text = danmakuDraft
        danmakuDraft = ""
        let loader = DanmakuLoader(api: container.api, cacheRepository: container.danmakuCacheRepository)
        do {
            let sent = try await loader.sendDanmaku(
                episodeID: Int64(currentEpisodeID),
                playTimeMillis: playerController.currentTimeMillis,
                text: text,
                colorRGB: danmakuColorRGB,
                location: danmakuLocation
            )
            danmakuEngine.insertImmediate(sent, atPlayTimeMs: playerController.currentTimeMillis, viewportSize: videoViewportSize)
            danmakuCount += 1
        } catch {
            statusBanner = "发送弹幕失败：\(error.localizedDescription)"
            danmakuDraft = text
        }
    }

    private func performOpEdSkip(ruleMs: Int64) {
        let skipSeconds = Double(container.appSettingsState.snapshot.videoScaffold.opEdSkipDurationSeconds)
        triggeredSkipRulesMs.insert(ruleMs)
        activeSkipPromptRuleMs = nil
        playerController.seekBy(deltaSeconds: skipSeconds)
        danmakuEngine.clearActive()
        statusBanner = "Skipped OP/ED (+\(Int(skipSeconds))s)"
        reportWatchTogetherIfHost()
        let epID = Int64(currentEpisodeID)
        let sourceID = selectedMedia?.mediaSourceId ?? ""
        Task {
            _ = try? await container.api.episodes.reportAutoSkip(
                episodeId: epID,
                aniReportAutoSkipRequest: AniReportAutoSkipRequest(
                    mediaSourceId: sourceID,
                    time: Int(ruleMs / 1000),
                    timeMs: ruleMs
                )
            )
        }
    }

    #if canImport(UIKit)
    private func takeScreenshot() async {
        if let cgImage = try? await playerController.captureCurrentFrame() {
            capturedScreenshot = UIImage(cgImage: cgImage)
        } else {
            statusBanner = "Unable to capture frame right now"
        }
    }
    #endif

    private func handleScenePhaseChange(_ phase: ScenePhase) {
        guard phase == .background, playerController.isPlaying else { return }
        switch container.appSettingsState.snapshot.videoScaffold.backgroundBehavior {
        case .pause:
            playerController.pause()
        case .autoPictureInPicture:
            playerController.startPictureInPicture()
        case .backgroundAudio:
            break
        }
    }

    private func reportWatchTogetherIfHost() {
        guard container.watchTogetherManager.isInRoom, container.watchTogetherManager.isHost,
              let subj = subject, let ep = currentEpisode else { return }
        let nowMs = Int64(Date().timeIntervalSince1970 * 1000) + container.watchTogetherManager.serverClockOffsetMillis
        let watching = AniWatchTogetherWatchingInfo(
            subjectId: effectiveSubjectID,
            episodeId: currentEpisodeID,
            subjectName: subj.nameCn.isEmpty ? subj.name : subj.nameCn,
            episodeSort: ep.sort,
            episodeName: ep.nameCn.isEmpty ? ep.name : ep.nameCn,
            positionMillis: playerController.currentTimeMillis,
            positionAtMillis: nowMs,
            durationMillis: Int64(max(0, playerController.durationSeconds) * 1000),
            paused: !playerController.isPlaying,
            buffering: playerController.status == .buffering,
            loading: playerController.status == .loading,
            playbackRate: playerController.playbackSpeed
        )
        Task {
            await container.watchTogetherManager.reportState(memberState: .watching, watching: watching)
        }
    }

    private func applyWatchTogetherFollowerSync() {
        let wt = container.watchTogetherManager
        guard wt.isInRoom, !wt.isHost, wt.isFollowing,
              let playback = wt.snapshot?.playback else { return }

        if playback.info.episodeId != currentEpisodeID {
            if playback.info.subjectId == effectiveSubjectID {
                switchEpisode(to: playback.info.episodeId)
            } else if playback.info.subjectId > 0 {
                statusBanner = "房主正在观看《\(playback.info.subjectName)》第 \(playback.info.episodeSort) 话"
            }
            return
        }

        let nowServerMs = Int64(Date().timeIntervalSince1970 * 1000) + wt.serverClockOffsetMillis
        let elapsedMs = playback.info.paused ? 0 : max(0, nowServerMs - playback.info.positionAtMillis)
        let targetSec = Double(playback.info.positionMillis + Int64(Double(elapsedMs) * Double(playback.info.playbackRate))) / 1000.0

        if abs(playerController.currentTimeSeconds - targetSec) > 2.5 {
            playerController.seek(toSeconds: targetSec)
            danmakuEngine.clearActive()
        }
        if playback.info.paused && playerController.isPlaying {
            playerController.pause()
        } else if !playback.info.paused && !playerController.isPlaying && playerController.status != .idle && playerController.status != .loading {
            playerController.play()
        }
    }

    private func handlePlaybackProgressTick(seconds: Double) {
        guard seconds > 0, playerController.durationSeconds > 10 else { return }

        // Report periodic Watch Together heartbeat when hosting
        if container.watchTogetherManager.isInRoom && container.watchTogetherManager.isHost &&
            abs(seconds - lastWatchTogetherReportSeconds) >= 5 {
            lastWatchTogetherReportSeconds = seconds
            reportWatchTogetherIfHost()
        }

        // Check OP/ED auto-skip rules
        let nowMs = Int64(seconds * 1000)
        if let matchingRule = autoSkipRuleTimesMs.first(where: { ruleMs in
            !triggeredSkipRulesMs.contains(ruleMs) && nowMs >= (ruleMs - 1_000) && nowMs <= (ruleMs + 5_000)
        }) {
            if container.appSettingsState.snapshot.videoScaffold.autoSkipOpEd {
                performOpEdSkip(ruleMs: matchingRule)
            } else {
                activeSkipPromptRuleMs = matchingRule
            }
        } else if let currentPrompt = activeSkipPromptRuleMs, abs(nowMs - currentPrompt) > 10_000 {
            activeSkipPromptRuleMs = nil
        }

        // Save playback progress every 5 seconds into SQLite & pending sync queue.
        if !isLocalVideoMode, currentEpisodeID > 0, abs(seconds - lastSavedProgressSeconds) >= 5 {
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
        if container.appSettingsState.snapshot.videoScaffold.autoMarkDone,
           !hasAutoMarkedWatched && playerController.progressFraction >= 0.90,
           let subjID = subject?.id {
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

    private func statusLabel(for state: MediaSourceFetchState?) -> String {
        switch state {
        case .none, .idle: "Idle"
        case .working: "Searching..."
        case .succeeded(let count): "\(count) items"
        case .rateLimited(let s): "Rate limited (\(s)s)"
        case .failed(let msg): msg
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

private struct IdentifiableURL: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

private struct ConditionalAspectRatioModifier: ViewModifier {
    let active: Bool
    let ratio: CGFloat

    func body(content: Content) -> some View {
        if active {
            content.aspectRatio(ratio, contentMode: .fit)
        } else {
            content
        }
    }
}
