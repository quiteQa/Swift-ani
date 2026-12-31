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
#if canImport(Network)
import Network
#endif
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
    private let onOpenCommentThread: (_ episodeID: Int, _ commentID: String) -> Void

    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.dismiss) private var dismiss
    @Environment(\.layoutDirection) private var layoutDirection
    @FocusState private var isDanmakuFieldFocused: Bool

    @State private var currentEpisodeID: Int
    @State private var playbackOwnerID = ""
    @State private var activeLocalVideoURL: URL?
    @State private var activeLocalVideoTitle: String?
    @State private var hasSecurityScopedAccess = false
    @State private var showLocalVideoImporter = false
    @State private var landscapePage: LandscapePage?
    @State private var landscapeDownload: (item: AniMediaItem, standalone: Bool)?
    @State private var showSubtitleImporter = false
    @State private var subtitleImportLoadToken: UInt64 = 0
    @State private var subtitleImportIssue: String?
    @State private var subject: AniSubjectCollection?
    @State private var playerController: AniPlayerController
    @State private var danmakuEngine = DanmakuLayoutEngine()
    @State private var danmakuCount = 0
    @State private var danmakuAniCount = 0
    @State private var danmakuDandanplayCount = 0
    @State private var danmakuStatusText = ""
    @State private var isLoadingDanmaku = false
    @State private var isDanmakuAutoLoadEnabled = true
    @State private var isDanmakuDisplayEnabled = true
    @State private var selectedTab: EpisodeDetailTab = .details

    @State private var showControls = true
    @State private var controlsAutoHideTask: Task<Void, Never>?
    @State private var isGestureLocked = false
    @State private var isFullscreen = false
    @State private var isScrubbingProgress = false
    @State private var scrubPreviewSeconds: Double = 0
    @State private var activePlayerMenu: ActivePlayerMenu?
    @State private var showDanmakuStyleSheet = false
    @State private var wasPlayingBeforeDanmakuEdit = false
    @State private var lastWatchTogetherReportSeconds: Double = 0

    private enum ActivePlayerMenu: String, Identifiable, Equatable {
        case mediaSelector
        case more
        case settings
        case episodes
        case watchTogether

        var id: String { rawValue }

        var title: String {
            switch self {
            case .mediaSelector: "选择播放源"
            case .more: AniL10n.string(forKey: "player_more_controls", fallback: "More controls")
            case .settings: AniL10n.string(forKey: "player_playback_settings", fallback: "Playback settings")
            case .episodes: "选集"
            case .watchTogether: AniL10n.string(forKey: "watch_together_title", fallback: "一起看")
            }
        }
    }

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
    @State private var videoViewportSize = CGSize(width: 800, height: 450)

    @State private var danmakuSearchKeyword = ""
    @State private var danmakuSearchResults: [AniSubjectSearch] = []
    @State private var danmakuSelectedSubject: AniSubjectCollection?
    @State private var isSearchingDanmaku = false
    @State private var isLoadingDanmakuSubject = false
    @State private var danmakuSearchError: String?

    @State private var fetchTask: Task<Void, Never>?
    @State private var danmakuTask: Task<Void, Never>?
    @State private var preloadTask: Task<Void, Never>?
    @State private var alternativeDelay: Task<Void, Never>?
    @State private var verificationFallback = VerificationFallback()
    @State private var switchWait = PlaybackRouteHistory.Wait.none
    @State private var routeHistory = PlaybackRouteHistory()
    @State private var startupDeadlineTask: Task<Void, Never>?
    @State private var sourceIsRestricted = false
    @State private var retryAvailableAt: Date?
    @State private var retryingWithAVPlayer = false
    @State private var resolvingSince: Date?
    @State private var searchStartedAt = Date()
    @State private var captchaTimeoutTask: Task<Void, Never>?

    @State private var playbackSession = PlaybackSession()
    private var currentPlaybackRequestID: UInt64 { playbackSession.requestID }
    private var currentSelectionMode: PlaybackSession.Mode { playbackSession.mode }
    private var playbackPhase: PlaybackSession.Phase { playbackSession.phase }
    private var activePlayerLoadToken: UInt64? { playbackSession.loadToken }
    private var attemptedAutoSwitchMediaIDs: Set<String> { playbackSession.triedMediaIDs }

    private var monitoredLoadToken: UInt64? {
        guard scenePhase == .active, !isScrubbingProgress else { return nil }
        switch playerController.status {
        case .loading, .buffering, .playing: return playbackSession.loadToken
        default: return nil
        }
    }

    // OP/ED auto-skip
    @State private var autoSkipRuleTimesMs: [Int64] = []
    @State private var triggeredSkipRulesMs: Set<Int64> = []
    @State private var activeSkipPromptRuleMs: Int64?
    @State private var didSkipTimedIntro = false
    @State private var didSkipTimedOutro = false

    // Manual browse & source category filter inside media selector sheet
    @State private var selectorMode: MediaSelectorMode = .matched
    @State private var sourceCategoryFilter: MediaSourceCategoryFilter = .online
    @State private var rememberedSourceID: String?
    @State private var manualBrowseSourceID: String = ""
    @State private var manualBrowseKeyword: String = ""
    @State private var manualBrowseSubjects: [BrowsableSubject] = []
    @State private var manualBrowseSelectedSubject: BrowsableSubject?
    @State private var manualBrowseEpisodes: [AniMediaItem] = []
    @State private var isManualBrowsing = false
    @State private var pendingDownloadMediaID: String?
    @State private var downloadMessage: String?
    @State private var downloadCaptcha: DownloadCaptchaContext?

    // Captcha & screenshot sheets
    @State private var activeCaptchaContext: CaptchaChallengeContext?
    #if canImport(UIKit)
    @State private var capturedScreenshot: UIImage?
    #endif

    private struct CaptchaChallengeContext: Identifiable {
        let requestID: UInt64
        let media: AniMediaItem
        let mode: PlaybackSession.Mode
        let url: URL
        var id: String { "\(requestID)-\(url.absoluteString)" }
    }

    private struct OnlineDownloadRequest {
        let item: AniMediaItem
        let id: String
    }

    private struct DownloadCaptchaContext: Identifiable {
        let request: OnlineDownloadRequest
        let url: URL
        var id: String { request.id }
    }

    private enum EpisodeDetailTab: String, CaseIterable {
        case details
        case comments
        case danmaku

        var title: String {
            switch self {
            case .details: AniL10n.string(forKey: "episode_details_tab_details", fallback: "详情")
            case .comments: AniL10n.string(forKey: "episode_details_tab_comments", fallback: "评论")
            case .danmaku: AniL10n.string(forKey: "danmaku", fallback: "弹幕")
            }
        }
    }

    private enum MediaSelectorMode: String, CaseIterable {
        case matched
        case manualBrowse

        var title: String {
            switch self {
            case .matched: AniL10n.string(forKey: "media_selector_tab_matched", fallback: "自动匹配")
            case .manualBrowse: AniL10n.string(forKey: "media_selector_tab_browse", fallback: "手动搜源")
            }
        }
    }

    private enum MediaSourceCategoryFilter: String, CaseIterable {
        case online
        case bitTorrent
        case all

        var title: String {
            switch self {
            case .online: "在线源"
            case .bitTorrent: "BT 源"
            case .all: "全部"
            }
        }
    }

    private var groupedSurfaceBackground: Color {
        #if canImport(UIKit)
        Color(uiColor: .systemGroupedBackground)
        #else
        Color.clear
        #endif
    }

    private var groupedCardBackground: Color {
        #if canImport(UIKit)
        Color(uiColor: .secondarySystemGroupedBackground)
        #else
        Color.secondary.opacity(0.1)
        #endif
    }

    public init(
        subjectID: Int,
        episodeID: Int,
        container: AppContainer,
        onOpenSubject: @escaping (Int) -> Void = { _ in },
        onOpenCommentThread: @escaping (_ episodeID: Int, _ commentID: String) -> Void = { _, _ in }
    ) {
        self.initialSubjectID = subjectID
        self.initialEpisodeID = episodeID
        self.initialLocalVideoURL = nil
        self.initialLocalVideoTitle = nil
        self.container = container
        self.onOpenSubject = onOpenSubject
        self.onOpenCommentThread = onOpenCommentThread
        self._currentEpisodeID = State(initialValue: episodeID)
        self._playerController = State(initialValue: AniPlayerController(
            preferredEngine: container.appSettingsState.snapshot.videoScaffold.preferAVPlayer ? .avPlayer : nil
        ))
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
        self.onOpenCommentThread = { _, _ in }
        self._currentEpisodeID = State(initialValue: 0)
        self._playerController = State(initialValue: AniPlayerController(
            preferredEngine: container.appSettingsState.snapshot.videoScaffold.preferAVPlayer ? .avPlayer : nil
        ))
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

    private var isPhoneDevice: Bool {
        #if canImport(UIKit)
        UIDevice.current.userInterfaceIdiom == .phone
        #else
        false
        #endif
    }

    private func resolvedSafeAreaInsets(fallback: EdgeInsets) -> EdgeInsets {
        #if canImport(UIKit)
        if let scene = UIApplication.shared.connectedScenes
            .compactMap({ $0 as? UIWindowScene })
            .first(where: { $0.activationState == .foregroundActive }),
           let window = scene.windows.first(where: { $0.isKeyWindow }) ?? scene.windows.first {
            let ui = window.safeAreaInsets
            let layoutDir = window.effectiveUserInterfaceLayoutDirection
            let leading = layoutDir == .rightToLeft ? ui.right : ui.left
            let trailing = layoutDir == .rightToLeft ? ui.left : ui.right
            return EdgeInsets(
                top: max(fallback.top, ui.top),
                leading: max(fallback.leading, leading),
                bottom: max(fallback.bottom, ui.bottom),
                trailing: max(fallback.trailing, trailing)
            )
        }
        #endif
        return fallback
    }

    public var body: some View {
        episodePresentations
        .onChange(of: playerController.currentTimeSeconds) { _, newTime in
            observePlaybackPosition(newTime)
        }
        .task(id: monitoredLoadToken) {
            guard let token = monitoredLoadToken else { return }
            await watchPlaybackClock(token)
        }
        .task(id: retryAvailableAt) {
            guard let deadline = retryAvailableAt else { return }
            await updateRetryCountdown(until: deadline)
        }
        .onChange(of: monitoredLoadToken) { previous, current in
            if previous != nil, current == nil { playbackSession.resetPlaybackDeadline() }
        }
        .onChange(of: playerController.playbackSpeed) { _, newSpeed in
            if container.appSettingsState.snapshot.videoScaffold.rememberPlaybackSpeed {
                Task { await container.appSettingsState.update { $0.videoScaffold.playbackSpeed = newSpeed } }
            }
        }
        .onChange(of: isDanmakuDisplayEnabled) { _, newValue in
            danmakuEngine.config.enabled = newValue
            Task {
                await container.appSettingsState.update { $0.danmaku.enabled = newValue }
            }
        }
        .onChange(of: isDanmakuAutoLoadEnabled) { _, newValue in
            Task {
                await container.appSettingsState.update { $0.danmaku.autoLoad = newValue }
            }
            if newValue && danmakuCount == 0 && !isLoadingDanmaku && currentEpisodeID > 0 {
                startDanmakuLoad(overrideDandanplayEpisodeID: nil)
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
        .onChange(of: playerController.isPlaying) { _, _ in
            scheduleControlsAutoHide()
        }
        .onChange(of: presentedLandscapePage) { _, page in
            if page != nil { showControls = true }
            scheduleControlsAutoHide()
        }
        .onChange(of: container.appSettingsState.snapshot.videoScaffold.subtitleScalePercent) { _, _ in
            applySubtitlePreferences()
        }
        .onChange(of: container.appSettingsState.snapshot.videoScaffold.subtitleDelayMillis) { _, _ in
            applySubtitlePreferences()
        }
        .onChange(of: activePlayerMenu) { _, _ in
            scheduleControlsAutoHide()
        }
        .onChange(of: showControls) { _, _ in
            scheduleControlsAutoHide()
        }
        .onChange(of: scenePhase) { _, newPhase in
            playbackSession.resetPlaybackDeadline()
            handleScenePhaseChange(newPhase)
        }
        .onChange(of: isScrubbingProgress) { _, _ in
            playbackSession.resetPlaybackDeadline()
        }
        .onChange(of: container.watchTogetherManager.snapshot?.version) { _, _ in
            applyWatchTogetherFollowerSync()
        }
        .onDisappear {
            controlsAutoHideTask?.cancel()
            controlsAutoHideTask = nil
            playbackSession.reset(.cancelled)
            resetSearchDecision()
            fetchTask?.cancel()
            danmakuTask?.cancel()
            captchaTimeoutTask?.cancel()
            activeCaptchaContext = nil
            if isFullscreen || isPhoneDevice {
                isFullscreen = false
                container.onSetFullscreenOrientation?(false)
            }
            playerController.stop()
            playerController.onPlaybackReady = nil
            playerController.onPlaybackErrorWithToken = nil
            playerController.onPlaybackEnded = nil
            releaseSecurityScopedAccess()
        }
    }

    private var episodeLayout: some View {
        GeometryReader { proxy in
            let isLandscapeViewport = proxy.size.width > proxy.size.height
            let effectiveFullscreen = isFullscreen || (isPhoneDevice && isLandscapeViewport)
            let safeInsets = resolvedSafeAreaInsets(fallback: proxy.safeAreaInsets)
            let playerWidth = max(proxy.size.width, 1)
            let playerHeight = effectiveFullscreen ? max(proxy.size.height, 1) : (playerWidth * 9.0 / 16.0)

            ZStack(alignment: .top) {
                VStack(spacing: 0) {
                    videoSurface(isFullscreen: effectiveFullscreen, safeAreaInsets: safeInsets)
                        .frame(width: playerWidth, height: playerHeight)
                        .background(Color.black)
                        .simultaneousGesture(MagnifyGesture().onEnded { gesture in
                            guard !isGestureLocked, activePlayerMenu == nil, presentedLandscapePage == nil else { return }
                            if gesture.magnification >= 1.12 { playerController.aspectMode = 2 }
                            if gesture.magnification <= 0.88 { playerController.aspectMode = 0 }
                        })

                    if !effectiveFullscreen {
                        VStack(spacing: 0) {
                            danmakuComposerBar
                            Picker("分页", selection: $selectedTab) {
                                ForEach(EpisodeDetailTab.allCases, id: \.self) { tab in
                                    Text(tab.title).tag(tab)
                                }
                            }
                            .pickerStyle(.segmented)
                            .padding(.horizontal, 16)
                            .padding(.bottom, 10)
                        }
                        .background(groupedSurfaceBackground)

                        Divider()

                        ScrollView {
                            switch selectedTab {
                            case .details:
                                detailsTabContent
                            case .comments:
                                EpisodeCommentsView(
                                    episodeID: currentEpisodeID,
                                    container: container,
                                    onOpenThread: { onOpenCommentThread(currentEpisodeID, $0) }
                                )
                                .padding()
                            case .danmaku:
                                danmakuStatsTabContent
                            }
                        }
                        .scrollDismissesKeyboard(.interactively)
                        .background(groupedSurfaceBackground)
                        .transition(.opacity)
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
                .background(effectiveFullscreen ? Color.black : groupedSurfaceBackground)

            }
            #if os(iOS)
            .overlay(alignment: .leading) {
                if !isGestureLocked, activePlayerMenu == nil, activeCaptchaContext == nil,
                   downloadCaptcha == nil, !showDanmakuStyleSheet, capturedScreenshot == nil, !showLocalVideoImporter,
                   landscapePage == nil, !showSubtitleImporter {
                    playerBackSwipe(isFullscreen: effectiveFullscreen)
                }
            }
            #endif
            .animation(.easeInOut(duration: 0.24), value: activePlayerMenu)
            .sheet(item: Binding(
                get: { effectiveFullscreen ? nil : activePlayerMenu },
                set: { newMenu in
                    if !effectiveFullscreen && !isFullscreen {
                        activePlayerMenu = newMenu
                    }
                }
            )) { menu in
                playerMenuSheetContent(for: menu)
                    .presentationDetents([.medium, .large])
                    .presentationDragIndicator(.visible)
                    .presentationBackgroundInteraction(menu == .mediaSelector ? .enabled(upThrough: .medium) : .automatic)
                    .alert(
                        AniL10n.string(forKey: "episode_download_title", fallback: "Download"),
                        isPresented: Binding(get: { downloadMessage != nil && activePlayerMenu != nil },
                                             set: { if !$0 { downloadMessage = nil } })
                    ) {
                        Button("OK", role: .cancel) { downloadMessage = nil }
                    } message: {
                        Text(downloadMessage ?? "")
                    }
            }
            .onChange(of: effectiveFullscreen, initial: true) { _, fullscreen in
                if fullscreen {
                    if let menu = activePlayerMenu {
                        landscapePage = switch menu {
                        case .mediaSelector: .source
                        case .episodes: .episodes
                        case .more: .more
                        case .settings: .settings
                        case .watchTogether: .watchTogether
                        }
                        activePlayerMenu = nil
                    }
                    showDanmakuStyleSheet = false
                    isDanmakuFieldFocused = false
                } else {
                    landscapePage = nil
                    landscapeDownload = nil
                }
            }
            .onChange(of: isLandscapeViewport, initial: true) { _, landscape in
                guard isPhoneDevice else { return }
                if landscape {
                    if !isFullscreen {
                        isFullscreen = true
                    }
                } else if isFullscreen {
                    isFullscreen = false
                }
            }
        }
        .ignoresSafeArea(isFullscreen ? .container : [], edges: .all)
        .ignoresSafeArea(isFullscreen ? [] : .keyboard, edges: .bottom)
        .preferredColorScheme(container.appSettingsState.snapshot.theme.alwaysDarkInEpisodePage ? .dark : nil)
        .navigationTitle(activeLocalVideoTitle ?? currentEpisode.map { "第 \($0.sort) 话" } ?? "播放器")
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .statusBarHidden(isFullscreen)
        .toolbar {
            ToolbarItemGroup(placement: .keyboard) {
                Spacer()
                Button {
                    isDanmakuFieldFocused = false
                } label: {
                    Label("收起键盘", systemImage: "keyboard.chevron.compact.down")
                }
            }
        }
        #endif
    }

    private var episodePresentations: some View {
        episodeLayout
        .sheet(isPresented: $showDanmakuStyleSheet) {
            danmakuStyleSheet
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
        }
        #if canImport(WebKit) && canImport(UIKit)
        .sheet(item: Binding(get: { isFullscreen ? nil : activeCaptchaContext }, set: { value in
            if !isFullscreen, value == nil, let context = activeCaptchaContext { handleCaptchaCancelled(context) }
        })) { context in
            WebCaptchaSheetView(
                url: context.url, userAgent: verificationUserAgent(context.media),
                onCompleted: { _ in
                    handleCaptchaCompleted(context)
                },
                onCancel: {
                    handleCaptchaCancelled(context)
                }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: Binding(get: { isFullscreen ? nil : downloadCaptcha }, set: { if !isFullscreen { downloadCaptcha = $0 } })) { context in
            WebCaptchaSheetView(
                url: context.url, userAgent: verificationUserAgent(context.request.item),
                onCompleted: { _ in
                    downloadCaptcha = nil
                    enqueueOnlineDownload(context.request, allowCaptcha: false)
                },
                onCancel: { downloadCaptcha = nil }
            )
            .presentationDetents([.medium, .large])
        }
        #endif
        .alert(
            AniL10n.string(forKey: "episode_download_title", fallback: "Download"),
            isPresented: Binding(get: { downloadMessage != nil && (activePlayerMenu == nil || isFullscreen) },
                                 set: { if !$0 { downloadMessage = nil } })
        ) {
            Button("OK", role: .cancel) { downloadMessage = nil }
        } message: {
            Text(downloadMessage ?? "")
        }
        #if canImport(UIKit)
        .sheet(isPresented: Binding(
            get: { !isFullscreen && capturedScreenshot != nil },
            set: { if !isFullscreen && !$0 { capturedScreenshot = nil } }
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
                            preview: SharePreview("Animeko 截图", image: Image(uiImage: image))
                        ) {
                            Label("分享截图", systemImage: "square.and.arrow.up")
                        }
                        .buttonStyle(.borderedProminent)
                    }
                    .navigationTitle("截图")
                    .navigationBarTitleDisplayMode(.inline)
                    .toolbar {
                        ToolbarItem(placement: .cancellationAction) {
                            Button("关闭") { capturedScreenshot = nil }
                        }
                    }
                }
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
        }
        #endif
        .fileImporter(isPresented: $showSubtitleImporter, allowedContentTypes: Self.subtitleFileTypes) { result in
            switch result {
            case .success(let file):
                let token = subtitleImportLoadToken
                Task {
                    do {
                        let loaded = try await playerController.importSubtitle(from: file, loadToken: token)
                        subtitleImportIssue = loaded ? nil : AniL10n.string(forKey: "player_subtitle_import_failed", fallback: "Could not load this subtitle.")
                        if loaded && landscapePage == .loadSubtitle { landscapePage = .subtitleTracks }
                    } catch {
                        subtitleImportIssue = error.localizedDescription
                    }
                }
            case .failure(let error):
                if (error as NSError).code != NSUserCancelledError { subtitleImportIssue = error.localizedDescription }
            }
        }
        .fileImporter(
            isPresented: $showLocalVideoImporter,
            allowedContentTypes: Self.supportedLocalVideoTypes,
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
        .alert(
            AniL10n.string(forKey: "player_picture_in_picture", fallback: "Picture in Picture"),
            isPresented: Binding(
                get: { playerController.pictureInPictureFailure != nil },
                set: { if !$0 { playerController.pictureInPictureFailure = nil } }
            )
        ) {
            Button(AniL10n.string(forKey: "settings_media_source_done", fallback: "Done")) {
                playerController.pictureInPictureFailure = nil
            }
        } message: {
            if let failure = playerController.pictureInPictureFailure {
                Text(pictureInPictureErrorMessage(failure))
            }
        }
    }

    private func scheduleControlsAutoHide() {
        controlsAutoHideTask?.cancel()
        controlsAutoHideTask = nil
        guard showControls,
              playerController.isPlaying,
              !isScrubbingProgress,
              activePlayerMenu == nil,
              presentedLandscapePage == nil else {
            return
        }
        controlsAutoHideTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(4))
            guard !Task.isCancelled,
                  showControls,
                  playerController.isPlaying,
                  !isScrubbingProgress,
                  activePlayerMenu == nil,
                  presentedLandscapePage == nil else {
                return
            }
            withAnimation(.easeInOut(duration: 0.24)) {
                showControls = false
            }
        }
    }

    private func goBackFromPlayer(isFullscreen: Bool) {
        if isFullscreen {
            setFullscreenMode(false)
        } else {
            dismiss()
        }
    }

    #if os(iOS)
    private func playerBackSwipe(isFullscreen: Bool) -> some View {
        Color.clear
            .frame(width: 16)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .gesture(
                DragGesture(minimumDistance: 20, coordinateSpace: .global)
                    .onEnded { value in
                        let direction: CGFloat = layoutDirection == .leftToRight ? 1 : -1
                        let inward = value.translation.width * direction
                        guard inward >= 52, inward > abs(value.translation.height) * 1.5 else { return }
                        goBackFromPlayer(isFullscreen: isFullscreen)
                    }
            )
            .accessibilityHidden(true)
    }
    #endif

    private func setFullscreenMode(_ fullscreen: Bool) {
        if !fullscreen {
            landscapePage = nil
            landscapeDownload = nil
            activePlayerMenu = nil
        }
        if isFullscreen != fullscreen {
            isFullscreen = fullscreen
        }
        container.onSetFullscreenOrientation?(fullscreen)
        scheduleControlsAutoHide()
    }

    @ViewBuilder
    private func playerMenuSheetContent(for menu: ActivePlayerMenu) -> some View {
        switch menu {
        case .mediaSelector:
            mediaSelectorSheet
        case .more:
            NavigationStack {
                playerToolsBody
                    .navigationTitle(menu.title)
                    #if os(iOS)
                    .navigationBarTitleDisplayMode(.inline)
                    #endif
                    .toolbar {
                        ToolbarItem(placement: .confirmationAction) {
                            Button(AniL10n.string(forKey: "settings_media_source_done", fallback: "Done")) {
                                activePlayerMenu = nil
                            }
                        }
                    }
            }
        case .settings:
            playerSettingsSheet
        case .episodes:
            episodeListSheet
        case .watchTogether:
            WatchTogetherRoomSheetView(
                manager: container.watchTogetherManager,
                embedsInNavigationStack: true,
                onSyncToEpisode: { subjID, epID in
                    activePlayerMenu = nil
                    if subjID == effectiveSubjectID {
                        switchEpisode(to: epID)
                    } else {
                        onOpenSubject(subjID)
                    }
                },
                onClose: { activePlayerMenu = nil }
            )
        }
    }

    // MARK: - Video Surface & Controls

    private func videoSurface(isFullscreen landscapeFullscreen: Bool, safeAreaInsets: EdgeInsets) -> some View {
        ZStack {
            #if canImport(UIKit)
            AniVideoSurfaceView(
                controller: playerController,
                onEnhancementUnavailable: {
                    playerController.enhancementMode = 0
                    statusBanner = "视频增强不可用，已回退原生播放"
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
                currentVolume: { playerController.volume },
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

            if showControls && !landscapeFullscreen {
                portraitControls.transition(.opacity)
            }

            if let ruleMs = activeSkipPromptRuleMs, !isGestureLocked, presentedLandscapePage == nil {
                VStack {
                    Spacer()
                    HStack {
                        Spacer()
                        Button {
                            performOpEdSkip(ruleMs: ruleMs)
                        } label: {
                            Label("跳过片头/片尾", systemImage: "forward.end.fill")
                                .font(.caption.weight(.semibold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 9)
                                .modifier(PlayerGlassChrome(shape: Capsule()))
                        }
                        .buttonStyle(PlayerControlButtonStyle())
                        .padding(.trailing, landscapeFullscreen ? max(safeAreaInsets.trailing, 24) : 14)
                        .padding(.bottom, showControls
                            ? (landscapeFullscreen ? max(safeAreaInsets.bottom, 14) + 88 : 58)
                            : max(safeAreaInsets.bottom, 16))
                    }
                }
            }

            if isShowingPlayerActivityIndicator {
                VStack(spacing: 8) {
                    ProgressView()
                        .tint(.white)
                        .controlSize(.regular)
                    if let hint = loadingOverlayText {
                        Text(hint)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.white.opacity(0.9))
                    }
                }
                .padding(.horizontal, 18)
                .padding(.vertical, 14)
                .modifier(PlayerGlassChrome(shape: RoundedRectangle(cornerRadius: 16), interactive: false))
                .allowsHitTesting(false)
            } else if landscapeFullscreen, playbackPhase == .failed, let statusBanner,
                      presentedLandscapePage == nil, switchWait != .grace {
                Text(statusBanner)
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(12)
                    .modifier(PlayerGlassChrome(shape: RoundedRectangle(cornerRadius: 16), interactive: false))
                    .frame(maxWidth: 360)
                    .allowsHitTesting(false)
            }
            if landscapeFullscreen && (showControls || presentedLandscapePage != nil) {
                landscapeOverlay(insets: safeAreaInsets).transition(.opacity)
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

    private var isShowingPlayerActivityIndicator: Bool {
        if switchWait == .grace { return true }
        if playbackPhase == .failed || playbackPhase == .cancelled || playbackPhase == .awaitingCaptcha { return false }
        if playbackPhase == .preparingPlayer && playerController.status == .paused { return false }
        if playerController.status == .buffering || playerController.status == .loading {
            return true
        }
        if playbackPhase == .resolving || playbackPhase == .preparingPlayer {
            return true
        }
        if isFetchingSources && selectedMedia == nil && !isLocalVideoMode {
            return true
        }
        return false
    }

    private var loadingOverlayText: String? {
        if switchWait == .grace { return AniL10n.string(forKey: "player_route_wait") }
        switch playbackPhase {
        case .resolving:
            if currentSelectionMode == .automatic && routeHistory.count > 1 {
                return String(format: AniL10n.string(forKey: "player_routes_try"), routeHistory.count, PlaybackRouteHistory.limit)
            }
            return "正在解析片源..."
        case .awaitingCaptcha:
            return "等待完成验证..."
        case .preparingPlayer:
            if retryingWithAVPlayer { return AniL10n.string(forKey: "player_retry_native") }
            return "正在加载视频..."
        default:
            if isFetchingSources && selectedMedia == nil && !isLocalVideoMode {
                return "正在搜索片源..."
            }
            return playerController.status == .buffering ? "缓冲中..." : nil
        }
    }

    private var portraitControls: some View {
        return VStack(spacing: 0) {
            if isGestureLocked {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { isGestureLocked = false }
                    scheduleControlsAutoHide()
                } label: {
                    Label(AniL10n.string(forKey: "player_unlock_controls", fallback: "Unlock controls"), systemImage: "lock.fill")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 14)
                        .frame(minHeight: 44)
                        .modifier(PlayerGlassChrome(shape: Capsule()))
                }
                .buttonStyle(PlayerControlButtonStyle())
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 12)
                .padding(.top, 6)
                Spacer()
            } else {
                portraitPlayerHeader
                    .padding(.leading, 12)
                    .padding(.trailing, 12)
                    .padding(.top, 6)
                    .padding(.bottom, 10)
                    .background {
                        LinearGradient(colors: [.black.opacity(0.62), .clear], startPoint: .top, endPoint: .bottom)
                            .allowsHitTesting(false)
                    }

                Spacer(minLength: 0)
                if !isShowingPlayerActivityIndicator {
                    portraitTransport
                }
                Spacer(minLength: 0)

                VStack(spacing: 5) {
                    if isScrubbingProgress {
                        Text("\(formatTime(scrubPreviewSeconds)) / \(formatTime(playerController.durationSeconds))")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .padding(.horizontal, 12)
                            .padding(.vertical, 6)
                            .modifier(PlayerGlassChrome(shape: Capsule(), interactive: false))
                    }
                    HStack(spacing: 8) {
                        playerScrubber
                        playerIcon(
                            "arrow.up.left.and.arrow.down.right",
                            label: AniL10n.string(forKey: "player_enter_fullscreen", fallback: "Full screen")
                        ) { setFullscreenMode(true) }
                    }
                }
                .padding(.leading, 12)
                .padding(.trailing, 12)
                .padding(.top, 10)
                .padding(.bottom, 4)
                .foregroundStyle(.white)
                .background {
                    LinearGradient(colors: [.clear, .black.opacity(0.70)], startPoint: .top, endPoint: .bottom)
                        .allowsHitTesting(false)
                }
            }
        }
    }

    private var playerNetworkSpeed: String {
        guard let rate = playerController.networkReadBytesPerSecond else { return "—" }
        return ByteCountFormatter.string(fromByteCount: rate, countStyle: .file) + "/s"
    }

    private var portraitPlayerHeader: some View {
        HStack(spacing: 10) {
            playerIcon(
                "chevron.left",
                label: AniL10n.string(forKey: "media_selector_manual_back", fallback: "Back")
            ) { goBackFromPlayer(isFullscreen: false) }

            VStack(alignment: .leading, spacing: 3) {
                if let localTitle = activeLocalVideoTitle, !localTitle.isEmpty {
                    Text(localTitle)
                        .font(.subheadline.weight(.semibold))
                } else if let ep = currentEpisode {
                    let title = ep.nameCn.isEmpty ? ep.name : ep.nameCn
                    Text(title.isEmpty ? "第 \(ep.sort) 话" : "第 \(ep.sort) 话 · \(title)")
                        .font(.subheadline.weight(.semibold))
                }
            }
            .lineLimit(1)
            .foregroundStyle(.white)
            .shadow(color: .black.opacity(0.45), radius: 2, y: 1)

            Spacer(minLength: 4)

            PlayerGlassGroup(spacing: 6) {
                HStack(spacing: 6) {
                    if !isLocalVideoMode, (subject == nil || selectedTab != .details) {
                        playerIcon("play.tv", label: ActivePlayerMenu.mediaSelector.title) {
                            activePlayerMenu = .mediaSelector
                        }
                    }
                    playerIcon("ellipsis", label: ActivePlayerMenu.more.title) {
                        activePlayerMenu = .more
                    }
                }
            }
        }
    }

    private var portraitTransport: some View {
        PlayerGlassGroup(spacing: 12) {
            HStack(spacing: 14) {
                playerIcon(
                    "gobackward.10",
                    label: AniL10n.string(forKey: "player_seek_back", fallback: "Back 10 seconds"),
                    size: 44
                ) { seekRelative(-10) }

                playerIcon(
                    playerController.isPlaying ? "pause.fill" : "play.fill",
                    label: playerController.isPlaying
                        ? AniL10n.string(forKey: "player_pause_action", fallback: "Pause")
                        : AniL10n.string(forKey: "player_play_action", fallback: "Play"),
                    size: 56,
                    prominent: true
                ) {
                    playerController.togglePlayPause()
                    reportWatchTogetherIfHost()
                    scheduleControlsAutoHide()
                }

                playerIcon(
                    "goforward.10",
                    label: AniL10n.string(forKey: "player_seek_forward", fallback: "Forward 10 seconds"),
                    size: 44
                ) { seekRelative(10) }
            }
        }
    }

    private func playerIcon(
        _ symbol: String, label: String, size: CGFloat = 44, prominent: Bool = false, action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: prominent ? 25 : size > 44 ? 21 : 16, weight: .semibold))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: size, height: size)
                .contentShape(Circle())
                .modifier(PlayerGlassChrome(shape: Circle(), prominent: prominent))
        }
        .buttonStyle(PlayerControlButtonStyle())
        .accessibilityLabel(label)
    }

    private var playerScrubber: some View {
        let duration = playerController.durationSeconds
        let displayed = isScrubbingProgress ? scrubPreviewSeconds : playerController.currentTimeSeconds
        let progress = duration > 0 ? min(max(displayed / duration, 0), 1) : 0
        let buffered = duration > 0 ? min(max(playerController.bufferedSeconds / duration, 0), 1) : 0
        return HStack(spacing: 10) {
            Text(formatTime(displayed))
                .foregroundStyle(.white)
                .accessibilityHidden(true)
            GeometryReader { geometry in
                let width = max(geometry.size.width, 1)
                let height: CGFloat = isScrubbingProgress ? 7 : 4
                ZStack(alignment: .leading) {
                    Capsule().fill(.white.opacity(0.24)).frame(height: height)
                    Capsule().fill(.white.opacity(0.46)).frame(width: width * buffered, height: height)
                    Capsule().fill(.white).frame(width: width * progress, height: height)
                    if duration > 0 {
                        Circle()
                            .fill(.white)
                            .frame(width: isScrubbingProgress ? 12 : 8, height: isScrubbingProgress ? 12 : 8)
                            .offset(x: min(max(width * progress - 4, 0), max(width - 8, 0)))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .contentShape(Rectangle())
                .gesture(
                    DragGesture(minimumDistance: 0)
                        .onChanged { value in
                            guard duration > 0 else { return }
                            if !isScrubbingProgress {
                                isScrubbingProgress = true
                                controlsAutoHideTask?.cancel()
                            }
                            scrubPreviewSeconds = min(max(value.location.x / width, 0), 1) * duration
                        }
                        .onEnded { value in
                            guard isScrubbingProgress else { return }
                            isScrubbingProgress = false
                            let time = min(max(value.location.x / width, 0), 1) * duration
                            playerController.seek(toSeconds: time)
                            danmakuEngine.clearActive()
                            reportWatchTogetherIfHost()
                            scheduleControlsAutoHide()
                        }
                )
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(AniL10n.string(forKey: "player_seek_progress", fallback: "Playback progress"))
                .accessibilityValue("\(formatTime(displayed)) / \(formatTime(duration))")
                .accessibilityAdjustableAction { direction in
                    guard duration > 0 else { return }
                    switch direction {
                    case .increment: seekRelative(10)
                    case .decrement: seekRelative(-10)
                    @unknown default: break
                    }
                }
            }
            .frame(height: 32)
            Text(formatTime(duration))
                .foregroundStyle(.white.opacity(0.78))
                .accessibilityHidden(true)
        }
        .font(.caption.weight(.semibold).monospacedDigit())
    }

    private var presentedLandscapePage: LandscapePage? {
        #if canImport(WebKit) && canImport(UIKit)
        if activeCaptchaContext != nil || downloadCaptcha != nil { return .captcha }
        #endif
        #if canImport(UIKit)
        if capturedScreenshot != nil { return .screenshot }
        #endif
        return landscapePage
    }

    private func dismissLandscapeMenu() {
        if let context = activeCaptchaContext {
            handleCaptchaCancelled(context)
            return
        }
        if downloadCaptcha != nil {
            downloadCaptcha = nil
            return
        }
        #if canImport(UIKit)
        capturedScreenshot = nil
        #endif
        landscapePage = nil
        landscapeDownload = nil
        scheduleControlsAutoHide()
    }

    private var landscapeTitle: String {
        if let title = activeLocalVideoTitle, !title.isEmpty { return title }
        let name = subject.map { $0.nameCn.isEmpty ? $0.name : $0.nameCn } ?? ""
        let number = currentEpisode.map {
            String(format: AniL10n.string(forKey: "media_selector_episode_label"), "\($0.sort)")
        } ?? ""
        let title = [name, number].filter { !$0.isEmpty }.joined(separator: " · ")
        return title.isEmpty ? selectedMedia?.originalTitle ?? "" : title
    }

    private func landscapeOverlay(insets: EdgeInsets) -> some View {
        GeometryReader { proxy in
            let edge = max(18, max(insets.leading, insets.trailing) + 6)
            let bottom = max(16, insets.bottom + 5)
            let top = max(6, insets.top)
            let size = CGSize(width: max(1, proxy.size.width - 2 * edge),
                              height: max(1, min(480, proxy.size.height - top - bottom - 24)))
            let page = presentedLandscapePage
            ZStack(alignment: .bottomTrailing) {
                if !isGestureLocked {
                    landscapeTopControls
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    landscapeSpeed
                        .frame(maxHeight: .infinity, alignment: .center)
                }
                landscapeLeftControls
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)

                if page != nil {
                    Color.clear.contentShape(Rectangle())
                        .padding(-max(edge, max(top, bottom)))
                        .onTapGesture { dismissLandscapeMenu() }
                        .accessibilityHidden(true)
                }
                if !isGestureLocked || page != nil {
                    LandscapePlayerDock(page: page, available: size) {
                        landscapeTransport
                    } menu: {
                        if let page { landscapeMenu(page, height: size.height) }
                    }
                    .accessibilityAddTraits(page == nil ? [] : .isModal)
                    .accessibilityAction(.escape) {
                        if let parent = page?.parent { landscapePage = parent }
                        else { dismissLandscapeMenu() }
                    }
                }
            }
            .foregroundStyle(.white)
            .padding(.horizontal, edge)
            .padding(.top, top)
            .padding(.bottom, bottom)
        }
    }

    private func landscapeButton(_ symbol: String, _ key: String, action: @escaping () -> Void) -> some View {
        Button {
            action()
            scheduleControlsAutoHide()
        } label: {
            Image(systemName: symbol)
                .font(.system(size: 19, weight: .medium))
                .contentTransition(.symbolEffect(.replace))
                .frame(width: 44, height: 44)
                .contentShape(Rectangle())
        }
        .buttonStyle(PlayerControlButtonStyle())
        .accessibilityLabel(AniL10n.string(forKey: key))
    }

    private var landscapeTopControls: some View {
        ZStack(alignment: .top) {
            Text(landscapeTitle)
                .font(.subheadline.weight(.semibold))
                .lineLimit(1)
                .truncationMode(.middle)
                .shadow(color: .black.opacity(0.75), radius: 2, y: 1)
                .padding(.horizontal, 104)
                .allowsHitTesting(false)
            HStack(alignment: .top) {
                HStack(spacing: 0) {
                    landscapeButton("xmark", "player_exit_fullscreen") { setFullscreenMode(false) }
                    landscapeButton("arrow.up.left.and.arrow.down.right", "video_player_aspect_ratio") {
                        playerController.aspectMode = (playerController.aspectMode + 1) % 3
                    }
                    .accessibilityValue(aspectNames[min(2, max(0, playerController.aspectMode))])
                    #if os(iOS)
                    if playerController.activeEngine == .avPlayer {
                        EpisodeAirPlayPicker().frame(width: 44, height: 44)
                    }
                    #endif
                }
                .padding(.horizontal, 4)
                .modifier(PlayerGlassChrome(shape: Capsule(), interactive: false))
                .padding(.top, 21)
                Spacer()
                VStack(alignment: .trailing, spacing: 6) {
                    LandscapePlayerStatus()
                    if playerController.isPictureInPictureSupported {
                        let active = playerController.isContinuingInPictureInPicture
                        landscapeButton(active ? "pip.exit" : "pip.enter", active ? "player_pip_exit" : "player_picture_in_picture") {
                            if active { playerController.stopPictureInPicture() }
                            else { playerController.startPictureInPicture() }
                        }
                        .modifier(PlayerGlassChrome(shape: Circle()))
                    }
                }
            }
        }
    }

    private var landscapeLeftControls: some View {
        VStack(spacing: 0) {
            #if canImport(UIKit)
            if !isGestureLocked {
                landscapeButton("camera", "player_capture_frame") { Task { await takeScreenshot() } }
            }
            #endif
            landscapeButton(isGestureLocked ? "lock.fill" : "lock.open",
                            isGestureLocked ? "player_unlock_controls" : "player_lock_controls") {
                isGestureLocked.toggle()
            }
        }
        .modifier(PlayerGlassChrome(shape: Capsule(), interactive: false))
    }

    private var landscapeSpeed: some View {
        let settings = container.appSettingsState.snapshot.videoScaffold
        let low = settings.minPlaybackSpeed
        let high = max(low, settings.maxPlaybackSpeed)
        let speed = playerController.playbackSpeed
        return VStack(spacing: 0) {
            landscapeButton("plus.circle", "player_rate_increase") {
                playerController.playbackSpeed = min(max(speed + 0.25, low), high)
            }.disabled(speed >= high)
            Button {
                playerController.playbackSpeed = min(max(1, low), high)
                scheduleControlsAutoHide()
            } label: {
                Text(playbackRateLabel(speed))
                    .font(.subheadline.weight(.semibold).monospacedDigit())
                    .lineLimit(1).minimumScaleFactor(0.7)
                    .frame(width: 48, height: 44)
                    .contentShape(Rectangle())
            }
            .buttonStyle(PlayerControlButtonStyle())
            .accessibilityLabel(AniL10n.string(forKey: "player_rate_reset"))
            .accessibilityValue(playbackRateLabel(speed))
            landscapeButton("minus.circle", "player_rate_decrease") {
                playerController.playbackSpeed = min(max(speed - 0.25, low), high)
            }.disabled(speed <= low)
        }
        .modifier(PlayerGlassChrome(shape: Capsule(), interactive: false))
    }

    private var landscapeTransport: some View {
        HStack(spacing: 0) {
            landscapeButton("gobackward.10", "player_seek_back") { seekRelative(-10) }
            landscapeButton(playerController.isPlaying ? "pause.fill" : "play.fill",
                            playerController.isPlaying ? "player_pause_action" : "player_play_action") {
                playerController.togglePlayPause()
                reportWatchTogetherIfHost()
            }
            landscapeButton("goforward.10", "player_seek_forward") { seekRelative(10) }
            playerScrubber.padding(.horizontal, 8)
            landscapeButton("gearshape.fill", "player_more_controls") {
                guard !isScrubbingProgress else { return }
                landscapePage = .root
            }
        }
        .padding(.horizontal, 6)
    }

    private var aspectNames: [String] {
        ["video_player_aspect_fit", "video_player_aspect_stretch", "video_player_aspect_crop"]
            .map { AniL10n.string(forKey: $0) }
    }

    @ViewBuilder
    private func landscapeMenu(_ page: LandscapePage, height: CGFloat) -> some View {
        VStack(spacing: 0) {
            if page != .root && page != .captcha {
                HStack(spacing: 0) {
                    Button {
                        if let parent = page.parent { landscapePage = parent }
                        else { dismissLandscapeMenu() }
                    } label: {
                        HStack(spacing: 12) {
                            Label(page.label.title, systemImage: page.label.icon)
                            Spacer(minLength: 4)
                            Image(systemName: "chevron.down").font(.subheadline.weight(.semibold))
                        }
                        .frame(minHeight: 48)
                        .contentShape(Rectangle())
                    }
                    .accessibilityHint(AniL10n.string(forKey: page.parent == nil ? "image_viewer_close" : "media_selector_manual_back"))
                    if page == .source {
                        landscapeButton("arrow.clockwise", "subject_details_refresh") {
                            startMediaFetch(autoSelect: false)
                        }
                    }
                }
                .font(.body.weight(.semibold))
                .padding(.horizontal, 18).padding(.top, 4)
                Divider().padding(.horizontal, 16)
            }
            switch page {
            case .source:
                mediaSelectorBody
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                    .frame(height: max(1, height - 56))
            case .watchTogether:
                WatchTogetherRoomSheetView(
                    manager: container.watchTogetherManager, embedsInNavigationStack: false,
                    onSyncToEpisode: { subjectID, episodeID in
                        dismissLandscapeMenu()
                        if subjectID == effectiveSubjectID { switchEpisode(to: episodeID) }
                        else { onOpenSubject(subjectID) }
                    },
                    onClose: { dismissLandscapeMenu() }
                )
                .scrollContentBackground(.hidden)
                .frame(height: max(1, height - 56))
            case .captcha:
                landscapeCaptcha.frame(height: height)
            case .episodes:
                let rows = max(1, subject?.episodes.count ?? 0)
                landscapeEpisodes.frame(height: max(1, min(height - 56, CGFloat(rows) * 52)))
            default:
                ViewThatFits(in: .vertical) {
                    landscapeMenuRows(page).fixedSize(horizontal: false, vertical: true)
                    ScrollView { landscapeMenuRows(page) }
                }
            }
        }
        .buttonStyle(.plain)
        .tint(.cyan)
        .dynamicTypeSize(...DynamicTypeSize.xxxLarge)
    }

    @ViewBuilder
    private var landscapeCaptcha: some View {
        #if canImport(WebKit) && canImport(UIKit)
        if let context = activeCaptchaContext {
            WebCaptchaSheetView(url: context.url, userAgent: verificationUserAgent(context.media), onCompleted: { _ in handleCaptchaCompleted(context) },
                                onCancel: { handleCaptchaCancelled(context) })
                .id(context.id)
        } else if let context = downloadCaptcha {
            WebCaptchaSheetView(url: context.url, userAgent: verificationUserAgent(context.request.item), onCompleted: { _ in
                downloadCaptcha = nil
                enqueueOnlineDownload(context.request, allowCaptcha: false)
            }, onCancel: { downloadCaptcha = nil })
            .id(context.id)
        }
        #else
        EmptyView()
        #endif
    }

    private var landscapeEpisodes: some View {
        let all = subject?.episodes ?? []
        let ordered = all.filter { $0.type == .main } + all.filter { $0.type != .main }
        return ScrollViewReader { reader in
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(ordered, id: \.episodeId) { ep in
                        let name = ep.nameCn.isEmpty ? ep.name : ep.nameCn
                        let number = String(format: AniL10n.string(forKey: "media_selector_episode_label"), "\(ep.sort)")
                        playerTrackRow(name: name.isEmpty ? number : "\(number) · \(name)",
                                       selected: Int(ep.episodeId) == currentEpisodeID) {
                            dismissLandscapeMenu()
                            switchEpisode(to: Int(ep.episodeId))
                        }
                        .id(Int(ep.episodeId))
                    }
                }
                .padding(.horizontal, 18)
            }
            .onAppear { reader.scrollTo(currentEpisodeID, anchor: .center) }
        }
    }

    private func landscapeMenuRows(_ page: LandscapePage) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            landscapeMenuActions(page)
        }
        .font(.body)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 18).padding(.vertical, 9)
    }

    @ViewBuilder
    private func landscapeDownloads(_ item: AniMediaItem, standalone: Bool) -> some View {
        switch item.download {
        case .magnetLink, .httpTorrentFile:
            ForEach([false, true], id: \.self) { remote in
                Button {
                    submitTorrentDownload(item, remote: remote)
                    dismissLandscapeMenu()
                } label: {
                    Label(AniL10n.string(forKey: remote ? "episode_download_qbt" : "episode_download_device"),
                          systemImage: remote ? "server.rack" : "arrow.down.to.line")
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(Rectangle())
                }
            }
        case .webVideo, .httpStreaming:
            Button {
                enqueueOnlineDownload(onlineDownloadRequest(item, standalone: standalone))
                dismissLandscapeMenu()
            } label: {
                Label(AniL10n.string(forKey: "episode_download_online"), systemImage: "arrow.down.to.line")
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
        case .localFile:
            EmptyView()
        }
    }

    private static var subtitleFileTypes: [UTType] {
        ["srt", "ass", "ssa", "vtt", "ttml", "sup"].map { UTType(filenameExtension: $0) ?? UTType(importedAs: "org.animeko.subtitle.\($0)") }
    }

    private func landscapeMenuLink(_ page: LandscapePage) -> some View {
        Button {
            if page == .download, let item = selectedMedia {
                landscapeDownload = (item, false)
            }
            landscapePage = page
        } label: {
            HStack {
                Label(page.label.title, systemImage: page.label.icon)
                Spacer()
                Image(systemName: "chevron.forward")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    private func landscapeMenuActions(_ page: LandscapePage) -> some View {
        let settings = container.appSettingsState.snapshot.videoScaffold
        switch page {
        case .root:
            landscapeMenuLink(.more)
            landscapeMenuLink(.loadSubtitle)
            landscapeMenuLink(.audio)
        case .more:
            if !isLocalVideoMode {
                landscapeMenuLink(.source)
                if subject?.episodes.isEmpty == false { landscapeMenuLink(.episodes) }
                if let item = selectedMedia {
                    switch item.download {
                    case .localFile: EmptyView()
                    default: landscapeMenuLink(.download).disabled(pendingDownloadMediaID != nil)
                    }
                }
            }
            landscapeMenuLink(.danmaku)
            landscapeMenuLink(.settings)
            if container.appSettingsState.snapshot.watchTogether.enabled {
                landscapeMenuLink(.watchTogether)
            }
            Button {
                dismissLandscapeMenu()
                showLocalVideoImporter = true
            } label: {
                Label(AniL10n.string(forKey: "player_open_local_video"), systemImage: "folder")
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                    .contentShape(Rectangle())
            }
        case .settings:
            Picker(AniL10n.string(forKey: "video_player_aspect_ratio"), selection: $playerController.aspectMode) {
                ForEach(Array(aspectNames.enumerated()), id: \.offset) { index, title in
                    Text(title).tag(index)
                }
            }
            .pickerStyle(.segmented)
            .padding(.vertical, 6)
            landscapeMenuLink(.enhancement)
            landscapeMenuLink(.skip)
            landscapeMenuLink(.subtitleStyle)
            LabeledContent(AniL10n.string(forKey: "player_network_speed"), value: playerNetworkSpeed)
                .font(.subheadline.monospacedDigit())
                .padding(.vertical, 8)
        case .enhancement:
            ForEach(0..<3, id: \.self) { mode in
                let key = ["video_player_off", "video_player_performance", "video_player_quality"][mode]
                playerTrackRow(name: AniL10n.string(forKey: key), selected: playerController.enhancementMode == mode) {
                    playerController.enhancementMode = mode
                }
            }
        case .download, .sourceDownload:
            if let choice = landscapeDownload {
                Text(choice.item.originalTitle).font(.caption).lineLimit(2).foregroundStyle(.secondary)
                landscapeDownloads(choice.item, standalone: choice.standalone).disabled(pendingDownloadMediaID != nil)
            }
        case .screenshot:
            #if canImport(UIKit)
            if let image = capturedScreenshot {
                Image(uiImage: image).resizable().scaledToFit()
                    .clipShape(RoundedRectangle(cornerRadius: 12))
                ShareLink(item: Image(uiImage: image), preview: SharePreview(landscapeTitle, image: Image(uiImage: image))) {
                    Label(AniL10n.string(forKey: "video_player_screenshot_share"), systemImage: "square.and.arrow.up")
                        .frame(minHeight: 44)
                }
            }
            #else
            EmptyView()
            #endif
        case .browseSources:
            ForEach(activeSources.filter(\.supportsBrowsing), id: \.mediaSourceId) { source in
                playerTrackRow(name: source.displayName, selected: source.mediaSourceId == manualBrowseSourceID) {
                    if source.mediaSourceId != manualBrowseSourceID {
                        manualBrowseSourceID = source.mediaSourceId
                        manualBrowseSelectedSubject = nil
                        manualBrowseSubjects = []
                        manualBrowseEpisodes = []
                    }
                    landscapePage = .source
                }
            }
        case .source, .episodes, .captcha, .watchTogether:
            EmptyView()
        case .skip:
            Toggle(page.label.title, isOn: playbackSetting(\.autoSkipOpEd))
                .frame(minHeight: 38)
            playerSettingStepper(
                AniL10n.string(forKey: "player_intro_seconds", fallback: "Opening duration"),
                value: playbackSetting(\.introSkipSeconds), range: 0...300,
                display: { formattedSkipDuration($0) }
            )
            playerSettingStepper(
                AniL10n.string(forKey: "player_outro_seconds", fallback: "Ending duration"),
                value: playbackSetting(\.outroSkipSeconds), range: 0...300,
                display: { formattedSkipDuration($0) }
            )
            Text(AniL10n.string(forKey: "player_skip_custom_help", fallback: "0 uses episode markers when both durations are zero."))
                .font(.caption)
                .foregroundStyle(.secondary)
        case .subtitleStyle:
            Group {
                playerSettingStepper(
                    AniL10n.string(forKey: "player_subtitle_size", fallback: "Subtitle size"),
                    value: playbackSetting(\.subtitleScalePercent), range: 50...200, step: 5,
                    display: { (Double($0) / 100).formatted(.percent) }
                )
                playerSettingStepper(
                    AniL10n.string(forKey: "player_subtitle_delay", fallback: "Subtitle delay"),
                    value: playbackSetting(\.subtitleDelayMillis), range: -10_000...10_000, step: 250,
                    display: { Duration.milliseconds($0).formatted(.units(allowed: [.seconds], width: .abbreviated, fractionalPart: .show(length: 2))) }
                )
                Button(AniL10n.string(forKey: "player_subtitle_reset", fallback: "Reset subtitle settings")) {
                    Task {
                        await container.appSettingsState.update {
                            $0.videoScaffold.subtitleScalePercent = 100
                            $0.videoScaffold.subtitleDelayMillis = 0
                        }
                    }
                }
                .disabled(settings.subtitleScalePercent == 100 && settings.subtitleDelayMillis == 0)
            }
            .disabled(!playerController.supportsExternalSubtitles)
            if !playerController.supportsExternalSubtitles { subtitleEngineHint }
        case .loadSubtitle:
            Button {
                subtitleImportIssue = nil
                subtitleImportLoadToken = playerController.currentLoadToken
                showSubtitleImporter = true
            } label: {
                Label(AniL10n.string(forKey: "player_subtitle_open_files", fallback: "Open from Files"), systemImage: "folder")
                    .frame(minHeight: 44)
            }
            .disabled(!playerController.supportsExternalSubtitles || playbackPhase != .playing)
            landscapeMenuLink(.subtitleTracks)
                .disabled(playerController.subtitleTracks.isEmpty)
                .foregroundStyle(playerController.subtitleTracks.isEmpty ? .secondary : .primary)
            if !playerController.supportsExternalSubtitles { subtitleEngineHint }
            if let subtitleImportIssue {
                Text(subtitleImportIssue)
                    .font(.caption)
                    .foregroundStyle(.red)
            }
        case .audio:
            Toggle(AniL10n.string(forKey: "video_player_mute"), isOn: $playerController.isMuted)
                .frame(minHeight: 44)
            if playerController.audioTracks.isEmpty {
                Text(AniL10n.string(forKey: "player_no_audio_tracks", fallback: "No audio tracks"))
                    .foregroundStyle(.secondary)
            }
            ForEach(playerController.audioTracks) { track in
                playerTrackRow(name: track.displayName, selected: track.isSelected) {
                    playerController.isMuted = false
                    Task { await playerController.selectAudioTrack(id: track.id) }
                }
            }
        case .subtitleTracks:
            playerTrackRow(
                name: AniL10n.string(forKey: "player_subtitle_off", fallback: "Subtitles off"),
                selected: !playerController.subtitleTracks.contains(where: \.isSelected)
            ) { Task { await playerController.selectSubtitleTrack(id: nil) } }
            ForEach(playerController.subtitleTracks) { track in
                playerTrackRow(name: track.displayName, selected: track.isSelected) {
                    Task { await playerController.selectSubtitleTrack(id: track.id) }
                }
            }
        case .danmaku:
            VStack(spacing: 9) {
                Toggle(AniL10n.string(forKey: "player_show_danmaku", fallback: "Show danmaku"), isOn: $isDanmakuDisplayEnabled)
                Toggle(AniL10n.string(forKey: "player_danmaku_auto_load", fallback: "Load danmaku automatically"), isOn: $isDanmakuAutoLoadEnabled)
                Toggle(AniL10n.string(forKey: "player_danmaku_top", fallback: "Top danmaku"), isOn: Binding(
                    get: { danmakuEngine.config.enableTop },
                    set: { value in
                        danmakuEngine.config.enableTop = value
                        Task { await container.appSettingsState.update { $0.danmaku.enableTop = value } }
                    }
                ))
                Toggle(AniL10n.string(forKey: "player_danmaku_bottom", fallback: "Bottom danmaku"), isOn: Binding(
                    get: { danmakuEngine.config.enableBottom },
                    set: { value in
                        danmakuEngine.config.enableBottom = value
                        Task { await container.appSettingsState.update { $0.danmaku.enableBottom = value } }
                    }
                ))
            }
            .padding(.vertical, 6)
            Stepper {
                Text(String(format: AniL10n.string(forKey: "subject_episode_danmaku_time_shift_current_offset"),
                            Duration.milliseconds(danmakuEngine.timeShiftMillis).formatted(.units(allowed: [.seconds]))))
            } onIncrement: {
                danmakuEngine.timeShiftMillis += 1_000
            } onDecrement: {
                danmakuEngine.timeShiftMillis -= 1_000
            }
            if !isLocalVideoMode && currentEpisodeID > 0 {
                Button(AniL10n.string(forKey: "player_reload_danmaku")) {
                    startDanmakuLoad(overrideDandanplayEpisodeID: nil)
                }
                .frame(minHeight: 44)
                .disabled(isLoadingDanmaku)
            }
        }
    }

    private var subtitleEngineHint: some View {
        Text(AniL10n.string(forKey: "player_subtitle_mpv_required", fallback: "External subtitles, size and delay are available with MPV."))
            .font(.caption)
            .foregroundStyle(.secondary)
    }

    private func formattedSkipDuration(_ seconds: Int) -> String {
        Duration.seconds(seconds).formatted(.units(allowed: [.seconds], width: .abbreviated))
    }

    private func playbackSetting<Value: Sendable>(_ key: WritableKeyPath<VideoScaffoldSettings, Value>) -> Binding<Value> {
        Binding(
            get: { container.appSettingsState.snapshot.videoScaffold[keyPath: key] },
            set: { value in
                Task { await container.appSettingsState.update { $0.videoScaffold[keyPath: key] = value } }
            }
        )
    }

    private func playerSettingStepper(
        _ title: String, value: Binding<Int>, range: ClosedRange<Int>, step: Int = 1, display: (Int) -> String
    ) -> some View {
        Stepper(value: value, in: range, step: step) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(display(value.wrappedValue))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
        }
        .frame(minHeight: 44)
    }

    private func playerTrackRow(name: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(name)
                Spacer()
                if selected { Image(systemName: "checkmark").foregroundStyle(.tint) }
            }
            .frame(minHeight: 44)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private func playbackRateLabel(_ rate: Float) -> String {
        rate.formatted(.number.precision(.fractionLength(0...2))) + "×"
    }

    private func seekRelative(_ seconds: Double) {
        playerController.seekBy(deltaSeconds: seconds)
        danmakuEngine.clearActive()
        reportWatchTogetherIfHost()
        scheduleControlsAutoHide()
    }

    // MARK: - Composer & Detail Tabs

    private var danmakuComposerBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Button {
                    showDanmakuStyleSheet = true
                } label: {
                    Circle()
                        .fill(Color(argb: 0xFF000000 | danmakuColorRGB))
                        .frame(width: 20, height: 20)
                        .overlay(Circle().stroke(Color.secondary.opacity(0.45), lineWidth: 1))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("弹幕颜色与位置")

                TextField(AniL10n.string(forKey: "send_danmaku", fallback: "发送弹幕..."), text: $danmakuDraft)
                    .font(.subheadline)
                    .focused($isDanmakuFieldFocused)
                    .submitLabel(.send)
                    .onSubmit {
                        if DanmakuValidation.isValidForSend(danmakuDraft) {
                            isDanmakuFieldFocused = false
                            Task { await sendDanmaku() }
                        }
                    }

                if isDanmakuFieldFocused {
                    Button {
                        isDanmakuFieldFocused = false
                    } label: {
                        Image(systemName: "keyboard.chevron.compact.down")
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("收起键盘")
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 9)
            .background(groupedCardBackground, in: Capsule())
            .overlay(Capsule().stroke(Color.primary.opacity(0.08), lineWidth: 0.5))

            Button {
                isDanmakuFieldFocused = false
                Task { await sendDanmaku() }
            } label: {
                Image(systemName: "arrow.up")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 34, height: 34)
                    .background(
                        DanmakuValidation.isValidForSend(danmakuDraft) ? Color.accentColor : Color.secondary.opacity(0.35),
                        in: Circle()
                    )
            }
            .buttonStyle(.plain)
            .disabled(!DanmakuValidation.isValidForSend(danmakuDraft))
            .accessibilityLabel("发送弹幕")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
    }

    private var danmakuStyleSheet: some View {
        let colorOptions: [UInt32] = [
            0xFFFFFF, 0xFE0302, 0xFF7204, 0xFFAA02,
            0xFFD302, 0x00CD00, 0x4266BE, 0xCC0273,
        ]
        return NavigationStack {
            Form {
                Section(AniL10n.string(forKey: "danmaku_send_style_location", fallback: "位置")) {
                    Picker("位置", selection: $danmakuLocation) {
                        Text("滚动").tag(DanmakuLocation.normal)
                        Text("顶部").tag(DanmakuLocation.top)
                        Text("底部").tag(DanmakuLocation.bottom)
                    }
                    .pickerStyle(.segmented)
                }
                Section(AniL10n.string(forKey: "danmaku_send_style_color", fallback: "颜色")) {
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
            .navigationTitle(AniL10n.string(forKey: "danmaku_send_style", fallback: "弹幕样式"))
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(AniL10n.string(forKey: "settings_media_source_done", fallback: "完成")) {
                        showDanmakuStyleSheet = false
                    }
                }
            }
        }
    }

    private var detailsTabContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let statusBanner, switchWait != .grace,
               !isShowingPlayerActivityIndicator || playbackPhase == .failed || playbackPhase == .awaitingCaptcha {
                HStack(spacing: 10) {
                    Image(systemName: "info.circle.fill")
                        .font(.subheadline)
                        .foregroundStyle(Color.accentColor)
                    Text(statusBanner)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if playbackPhase == .failed, let selectedMedia {
                        Button(AniL10n.string(forKey: "settings_mediasource_retry")) {
                            startResolveAndPlay(selectedMedia, mode: currentSelectionMode, reason: "manual_retry")
                        }
                        .disabled(retryAvailableAt != nil)
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.borderedProminent)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                    }
                    #if canImport(WebKit) && canImport(UIKit)
                    if playbackPhase == .failed, !sourceIsRestricted, retryAvailableAt == nil, let selectedMedia,
                       case .webVideo(let urlStr, _, nil) = selectedMedia.download,
                       let pageURL = URL(string: urlStr) {
                        Button("验证") {
                            presentCaptchaChallenge(
                                requestID: currentPlaybackRequestID,
                                media: selectedMedia,
                                mode: currentSelectionMode,
                                challengeURL: pageURL,
                                trigger: "manual_button"
                            )
                        }
                        .font(.caption.weight(.semibold))
                        .buttonStyle(.bordered)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                    }
                    #endif
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 11)
                .background(groupedCardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }

            if isLocalVideoMode, let localURL = activeLocalVideoURL {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(activeLocalVideoTitle ?? localURL.deletingPathExtension().lastPathComponent)
                            .font(.headline)
                        Text(localURL.lastPathComponent)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer()
                    Button("切换文件") {
                        showLocalVideoImporter = true
                    }
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                }
                .padding(14)
                .background(groupedCardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            } else if let subject {
                // Subject & current episode header card
                HStack(alignment: .center, spacing: 12) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(subject.nameCn.isEmpty ? subject.name : subject.nameCn)
                            .font(.headline)
                            .lineLimit(2)
                        if let ep = currentEpisode {
                            HStack(spacing: 6) {
                                Text("第 \(ep.sort) 话")
                                    .font(.caption2.weight(.semibold).monospacedDigit())
                                    .padding(.horizontal, 7)
                                    .padding(.vertical, 2)
                                    .background(Color.accentColor.opacity(0.14), in: Capsule())
                                    .foregroundStyle(Color.accentColor)
                                let epTitle = ep.nameCn.isEmpty ? ep.name : ep.nameCn
                                if !epTitle.isEmpty {
                                    Text(epTitle)
                                        .font(.subheadline)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                        }
                    }
                    Spacer(minLength: 8)
                    Button {
                        onOpenSubject(Int(subject.id))
                    } label: {
                        HStack(spacing: 3) {
                            Text(AniL10n.string(forKey: "subject_details", fallback: "详情"))
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.semibold))
                        }
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                }
                .padding(14)
                .background(groupedCardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))

                sourceSummaryCard

                // Horizontal scrollable episode thumbnail carousel with episode name below thumbnail
                let main = subject.episodes.filter { $0.type == .main }
                let strip = main.isEmpty ? subject.episodes : main
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(AniL10n.string(forKey: "episodes", fallback: "选集"))
                            .font(.headline)
                        Spacer()
                        Button {
                            activePlayerMenu = .episodes
                        } label: {
                            HStack(spacing: 3) {
                                Text("全部 \(strip.count) 话")
                                Image(systemName: "chevron.right")
                                    .font(.caption2.weight(.semibold))
                            }
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                        }
                        .buttonStyle(.plain)
                    }

                    ScrollViewReader { proxy in
                        ScrollView(.horizontal, showsIndicators: false) {
                            LazyHStack(alignment: .top, spacing: 12) {
                                ForEach(strip, id: \.episodeId) { ep in
                                    let isCurrent = Int(ep.episodeId) == currentEpisodeID
                                    let watched = ep.collectionType == .done
                                    let epTitle = ep.nameCn.isEmpty ? (ep.name.isEmpty ? "第 \(ep.sort) 话" : ep.name) : ep.nameCn
                                    let thumbURL = ep.imageMedium ?? ep.imageLarge ?? subject.imageLarge

                                    Button {
                                        switchEpisode(to: Int(ep.episodeId))
                                    } label: {
                                        VStack(alignment: .leading, spacing: 6) {
                                            ZStack(alignment: .bottomLeading) {
                                                Color.secondary.opacity(0.16)
                                                    .frame(width: 160, height: 90)
                                                    .overlay {
                                                        AniAsyncImage(urlString: thumbURL, contentMode: .fill)
                                                    }
                                                    .clipped()

                                                LinearGradient(
                                                    colors: [.clear, .black.opacity(0.72)],
                                                    startPoint: .center,
                                                    endPoint: .bottom
                                                )

                                                HStack {
                                                    Text("第 \(ep.sort) 话")
                                                        .font(.caption2.weight(.semibold).monospacedDigit())
                                                        .foregroundStyle(.white)
                                                        .padding(.horizontal, 7)
                                                        .padding(.vertical, 3)
                                                        .background(.ultraThinMaterial, in: Capsule())
                                                        .environment(\.colorScheme, .dark)

                                                    Spacer()

                                                    if isCurrent {
                                                        Image(systemName: "waveform")
                                                            .font(.caption2.bold())
                                                            .symbolEffect(.variableColor.iterative, isActive: playerController.isPlaying)
                                                            .foregroundStyle(.white)
                                                            .padding(5)
                                                            .background(Color.accentColor, in: Circle())
                                                    } else if watched {
                                                        Image(systemName: "checkmark.circle.fill")
                                                            .font(.caption)
                                                            .foregroundStyle(.white.opacity(0.92))
                                                    }
                                                }
                                                .padding(7)
                                            }
                                            .frame(width: 160, height: 90)
                                            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                            .overlay(
                                                RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                    .stroke(isCurrent ? Color.accentColor : Color.primary.opacity(0.08), lineWidth: isCurrent ? 2 : 0.5)
                                            )

                                            Text(epTitle)
                                                .font(.caption.weight(isCurrent ? .semibold : .regular))
                                                .foregroundStyle(isCurrent ? Color.accentColor : .primary)
                                                .lineLimit(2)
                                                .multilineTextAlignment(.leading)
                                                .frame(width: 160, alignment: .leading)
                                        }
                                        .frame(width: 160, alignment: .topLeading)
                                    }
                                    .buttonStyle(.plain)
                                    .id(Int(ep.episodeId))
                                }
                            }
                        }
                        .onAppear {
                            proxy.scrollTo(currentEpisodeID, anchor: .center)
                        }
                        .onChange(of: currentEpisodeID) { _, newID in
                            withAnimation(.easeInOut(duration: 0.25)) {
                                proxy.scrollTo(newID, anchor: .center)
                            }
                        }
                    }
                }
                .padding(14)
                .background(groupedCardBackground, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            }
        }
        .padding(16)
    }

    private var sourceSummaryCard: some View {
        HStack(spacing: 10) {
            Button {
                activePlayerMenu = .mediaSelector
            } label: {
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 10)
                        .fill(Color.accentColor.opacity(0.13))
                        .frame(width: 38, height: 38)
                        .overlay {
                            if isFetchingSources && selectedMedia == nil {
                                ProgressView().controlSize(.small)
                            } else {
                                Image(systemName: selectedMedia?.kind == .bitTorrent ? "arrow.up.arrow.down" : "play.tv")
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(Color.accentColor)
                            }
                        }
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(selectedMedia?.properties.alliance ?? ActivePlayerMenu.mediaSelector.title)
                                .font(.subheadline.weight(.semibold))
                                .foregroundStyle(.primary)
                                .lineLimit(1)
                            if let kind = selectedMedia?.kind {
                                Text(sourceKindLabel(kind))
                                    .font(.caption2.weight(.semibold))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.accentColor.opacity(0.13), in: Capsule())
                                    .foregroundStyle(Color.accentColor)
                                    .fixedSize()
                            }
                        }
                        Text(selectedMedia?.originalTitle ?? "\(candidateMatches.count) 个候选片源")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 3)
                    Image(systemName: "chevron.right")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityHint(ActivePlayerMenu.mediaSelector.title)
            if let selectedMedia, case .localFile = selectedMedia.download {
                EmptyView()
            } else if let selectedMedia {
                Divider().frame(height: 26)
                sourceDownloadControl(selectedMedia)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(groupedCardBackground, in: RoundedRectangle(cornerRadius: 16))
    }

    private var danmakuStatsTabContent: some View {
        VStack(alignment: .leading, spacing: 14) {
            // Standalone Danmaku Control Card
            VStack(alignment: .leading, spacing: 12) {
                Toggle("显示弹幕", isOn: $isDanmakuDisplayEnabled)

                Divider()

                Toggle("自动加载弹幕", isOn: $isDanmakuAutoLoadEnabled)

                Divider()

                HStack(spacing: 10) {
                    if isLoadingDanmaku {
                        ProgressView()
                            .controlSize(.small)
                    } else {
                        Image(systemName: danmakuCount > 0 ? "checkmark.circle.fill" : "captions.bubble")
                            .foregroundStyle(danmakuCount > 0 ? .green : .secondary)
                    }
                    Text(danmakuStatusText.isEmpty ? "已加载 \(danmakuCount) 条弹幕" : danmakuStatusText)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(maxWidth: .infinity, alignment: .leading)

                    Button(danmakuCount > 0 ? "刷新" : "加载") {
                        startDanmakuLoad(overrideDandanplayEpisodeID: nil)
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.bordered)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                    .disabled(isLoadingDanmaku || currentEpisodeID == 0)
                }
            }
            .padding(14)
            .background(groupedCardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            // Runtime Telemetry Card
            VStack(spacing: 10) {
                LabeledContent("播放引擎", value: playerController.activeEngine.displayName)
                Divider()
                LabeledContent("已加载弹幕", value: "\(danmakuCount)（Ani \(danmakuAniCount) · 弹弹 \(danmakuDandanplayCount)）")
                Divider()
                LabeledContent("时间偏移", value: "\(danmakuEngine.timeShiftMillis / 1000) 秒")
                Divider()
                LabeledContent("播放倍速", value: String(format: "%.2fx", playerController.playbackSpeed))
                if let bitrate = playerController.stats.observedBitrateKbps {
                    Divider()
                    LabeledContent("当前码率", value: String(format: "%.0f kbps", bitrate))
                }
                Divider()
                LabeledContent("丢帧数", value: "\(playerController.stats.droppedVideoFrames)")
            }
            .font(.subheadline)
            .padding(14)
            .background(groupedCardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            // Manual Dandanplay Episode ID Card
            VStack(alignment: .leading, spacing: 10) {
                Text("手动绑定弹弹play 剧集")
                    .font(.subheadline.weight(.semibold))
                HStack(spacing: 8) {
                    TextField("弹弹play 剧集 ID", text: $manualDandanplayEpisodeIDText)
                        .textFieldStyle(.roundedBorder)
                    Button("加载") {
                        startDanmakuLoad(overrideDandanplayEpisodeID: Int64(manualDandanplayEpisodeIDText))
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
                    .disabled(Int64(manualDandanplayEpisodeIDText) == nil)
                }
            }
            .padding(14)
            .background(groupedCardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))

            // Interactive Subject/Episode Danmaku Matcher Card
            VStack(alignment: .leading, spacing: 10) {
                Text("搜索番剧与分集弹幕")
                    .font(.subheadline.weight(.semibold))
                HStack(spacing: 8) {
                    TextField("搜索番剧名称...", text: $danmakuSearchKeyword)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { Task { await searchDanmakuSubjects() } }
                    Button("搜索") {
                        Task { await searchDanmakuSubjects() }
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                    .controlSize(.small)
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
                        Button("← 返回搜索结果") {
                            danmakuSelectedSubject = nil
                        }
                        .font(.caption.bold())

                        Text(selectedSub.nameCn.isEmpty ? selectedSub.name : selectedSub.nameCn)
                            .font(.subheadline.weight(.semibold))

                        ForEach(selectedSub.episodes, id: \.episodeId) { ep in
                            Button {
                                startDanmakuLoad(
                                    overrideDandanplayEpisodeID: nil,
                                    overrideEpisodeID: ep.episodeId,
                                    overrideSubjectID: ep.subjectId
                                )
                            } label: {
                                HStack {
                                    Text("第 \(ep.sort) 话")
                                        .font(.caption.bold())
                                    Text(ep.nameCn.isEmpty ? ep.name : ep.nameCn)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                    Spacer()
                                    Image(systemName: "captions.bubble")
                                        .font(.caption)
                                }
                                .padding(.vertical, 8)
                                .padding(.horizontal, 10)
                                .background(groupedSurfaceBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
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
                            .padding(.vertical, 8)
                            .padding(.horizontal, 10)
                            .background(groupedSurfaceBackground, in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(14)
            .background(groupedCardBackground, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
        .padding(16)
    }

    // MARK: - Media Selector & Manual Browse Sheet

    private var filteredCandidateMatches: [MediaMatch] {
        switch sourceCategoryFilter {
        case .online:
            return candidateMatches.filter { $0.media.kind == .web || $0.media.kind == .localCache }
        case .bitTorrent:
            return candidateMatches.filter { $0.media.kind == .bitTorrent }
        case .all:
            return candidateMatches
        }
    }

    private func sourceKindLabel(_ kind: MediaSourceKind) -> String {
        switch kind {
        case .web: "在线"
        case .bitTorrent: "BT"
        case .localCache: "缓存"
        }
    }

    private var mediaSelectorBody: some View {
        let onlineCount = candidateMatches.filter { $0.media.kind == .web || $0.media.kind == .localCache }.count
        let btCount = candidateMatches.filter { $0.media.kind == .bitTorrent }.count
        return VStack(spacing: 0) {
            Picker("模式", selection: $selectorMode) {
                ForEach(MediaSelectorMode.allCases, id: \.self) { mode in
                    Text(mode.title).tag(mode)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.top, 8)
            .padding(.bottom, 8)

            if selectorMode == .matched {
                HStack(spacing: 8) {
                    sourceCategoryPill(filter: .online, count: onlineCount)
                    sourceCategoryPill(filter: .bitTorrent, count: btCount)
                    sourceCategoryPill(filter: .all, count: candidateMatches.count)
                    Spacer()
                }
                .padding(.horizontal, 16)
                .padding(.bottom, 8)

                matchedSourcesList
            } else {
                manualBrowseView
            }
        }
    }

    private var mediaSelectorSheet: some View {
        NavigationStack {
            mediaSelectorBody
                .navigationTitle("选择播放源")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭") { activePlayerMenu = nil }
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

    private func sourceCategoryPill(filter: MediaSourceCategoryFilter, count: Int) -> some View {
        let isSelected = sourceCategoryFilter == filter
        return Button {
            withAnimation(.easeInOut(duration: 0.18)) {
                sourceCategoryFilter = filter
            }
        } label: {
            HStack(spacing: 4) {
                Text(filter.title)
                Text("\(count)")
                    .font(.caption2.monospacedDigit())
                    .opacity(0.8)
            }
            .font(.caption.weight(isSelected ? .semibold : .regular))
            .padding(.horizontal, 12)
            .padding(.vertical, 6)
            .background(
                isSelected ? Color.accentColor : Color.secondary.opacity(0.14),
                in: Capsule()
            )
            .foregroundStyle(isSelected ? .white : .primary)
        }
        .buttonStyle(.plain)
    }

    private struct SourceResultGroup: Identifiable {
        let id: String
        let displayName: String
        let kind: MediaSourceKind
        let supportsBrowsing: Bool
        let matches: [MediaMatch]
        let state: MediaSourceFetchState?
        let isRemembered: Bool
    }

    private var sortedSourceGroups: [SourceResultGroup] {
        let matchesBySource = Dictionary(grouping: filteredCandidateMatches, by: { $0.media.mediaSourceId })
        let categorySources = activeSources.filter { src in
            switch sourceCategoryFilter {
            case .online: src.kind == .web || src.kind == .localCache
            case .bitTorrent: src.kind == .bitTorrent
            case .all: true
            }
        }

        var groups = categorySources.map { src in
            SourceResultGroup(
                id: src.mediaSourceId,
                displayName: src.displayName,
                kind: src.kind,
                supportsBrowsing: src.supportsBrowsing,
                matches: matchesBySource[src.mediaSourceId] ?? [],
                state: sourceFetchStates[src.mediaSourceId],
                isRemembered: rememberedSourceID == src.mediaSourceId
            )
        }

        // Include any matched source not in activeSources (e.g. local cache).
        let knownIDs = Set(groups.map(\.id))
        for (sourceID, matches) in matchesBySource where !knownIDs.contains(sourceID) {
            if let first = matches.first {
                groups.append(SourceResultGroup(
                    id: sourceID,
                    displayName: first.media.properties.alliance.isEmpty ? sourceID : first.media.properties.alliance,
                    kind: first.media.kind,
                    supportsBrowsing: false,
                    matches: matches,
                    state: sourceFetchStates[sourceID],
                    isRemembered: rememberedSourceID == sourceID
                ))
            }
        }

        return groups.enumerated().sorted { lhs, rhs in
            let a = lhs.element
            let b = rhs.element
            let aHas = !a.matches.isEmpty
            let bHas = !b.matches.isEmpty
            if aHas != bHas { return aHas }

            if aHas && bHas {
                if a.isRemembered != b.isRemembered { return a.isRemembered }
                if a.kind != b.kind {
                    let aOnline = a.kind == .localCache || a.kind == .web
                    let bOnline = b.kind == .localCache || b.kind == .web
                    if aOnline != bOnline { return aOnline }
                }
                let aBestTier = a.matches.map(\.media.tier).min() ?? 99
                let bBestTier = b.matches.map(\.media.tier).min() ?? 99
                if aBestTier != bBestTier { return aBestTier < bBestTier }
                if a.matches.count != b.matches.count { return a.matches.count > b.matches.count }
                return lhs.offset < rhs.offset
            }

            let aWorking = { if case .working = a.state { return true }; return false }()
            let bWorking = { if case .working = b.state { return true }; return false }()
            if aWorking != bWorking { return aWorking }
            return lhs.offset < rhs.offset
        }.map(\.element)
    }

    private var matchedSourcesList: some View {
        let groups = sortedSourceGroups
        let withResults = groups.filter { !$0.matches.isEmpty }
        let withoutResults = groups.filter { $0.matches.isEmpty }
        return List {
            if isFetchingSources {
                HStack(spacing: 10) {
                    ProgressView()
                        .controlSize(.small)
                    Text("正在并发搜索 \(groups.count) 个数据源，有结果的源会自动置顶...")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            ForEach(withResults) { group in
                Section {
                    ForEach(group.matches, id: \.media.mediaId) { match in
                        HStack(spacing: 10) {
                            Button {
                                rememberAndPlay(match.media)
                                if container.appSettingsState.snapshot.videoScaffold.hideSelectorOnSelect {
                                    if landscapePage == .source { dismissLandscapeMenu() }
                                    activePlayerMenu = nil
                                }
                            } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(match.media.originalTitle)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(.primary)
                                            .lineLimit(2)
                                        Text("\(match.media.properties.alliance) · 优先级 \(match.media.tier) · \(match.kind == .exact ? "精确匹配" : "模糊匹配")")
                                            .font(.caption2)
                                            .foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    if selectedMedia?.mediaId == match.media.mediaId {
                                        Image(systemName: "checkmark.circle.fill")
                                            .foregroundStyle(Color.accentColor)
                                    }
                                }
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)

                            sourceDownloadControl(match.media)
                        }
                    }
                } header: {
                    HStack(spacing: 6) {
                        Text(sourceKindLabel(group.kind))
                            .font(.caption2.weight(.semibold))
                            .padding(.horizontal, 6)
                            .padding(.vertical, 2)
                            .background(
                                (group.kind == .bitTorrent ? Color.orange : Color.accentColor).opacity(0.16),
                                in: Capsule()
                            )
                            .foregroundStyle(group.kind == .bitTorrent ? .orange : Color.accentColor)
                        Text(group.displayName)
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(.primary)
                            .textCase(nil)
                        if group.isRemembered {
                            Text("上次选择")
                                .font(.caption2.weight(.semibold))
                                .padding(.horizontal, 6)
                                .padding(.vertical, 2)
                                .background(Color.green.opacity(0.16), in: Capsule())
                                .foregroundStyle(.green)
                        }
                        Spacer()
                        Text("\(group.matches.count) 条")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
            }

            if !withoutResults.isEmpty {
                Section(withResults.isEmpty ? "全部数据源" : "其余数据源") {
                    ForEach(withoutResults) { group in
                        Button {
                            if group.supportsBrowsing {
                                manualBrowseSourceID = group.id
                                selectorMode = .manualBrowse
                            }
                        } label: {
                            HStack(spacing: 8) {
                                Text(sourceKindLabel(group.kind))
                                    .font(.caption2.weight(.medium))
                                    .padding(.horizontal, 6)
                                    .padding(.vertical, 2)
                                    .background(Color.secondary.opacity(0.12), in: Capsule())
                                    .foregroundStyle(.secondary)
                                Text(group.displayName)
                                    .font(.subheadline)
                                    .foregroundStyle(.primary)
                                Spacer()
                                if case .working = group.state {
                                    ProgressView()
                                        .controlSize(.mini)
                                } else {
                                    Text(statusLabel(for: group.state))
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                }
                                if group.supportsBrowsing {
                                    Image(systemName: "chevron.right")
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(!group.supportsBrowsing)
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
                    if landscapePage == .source {
                        Button {
                            landscapePage = .browseSources
                        } label: {
                            HStack {
                                Text(browsableSources.first { $0.mediaSourceId == manualBrowseSourceID }?.displayName
                                     ?? AniL10n.string(forKey: "media_selector_sources"))
                                    .lineLimit(1)
                                Spacer()
                                Image(systemName: "chevron.forward")
                            }
                            .frame(minHeight: 36)
                            .contentShape(Rectangle())
                        }
                        .disabled(isManualBrowsing)
                    } else {
                        Picker("数据源", selection: $manualBrowseSourceID) {
                            ForEach(browsableSources, id: \.mediaSourceId) { src in
                                Text(src.displayName).tag(src.mediaSourceId)
                            }
                        }
                        .pickerStyle(.menu)
                    }
                }
                HStack {
                    TextField("搜索番剧名称...", text: $manualBrowseKeyword)
                        .textFieldStyle(.roundedBorder)
                        .onSubmit { Task { await runManualBrowseSearch() } }
                    Button("搜索") {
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
                        Button("← 返回搜索结果") {
                            manualBrowseSelectedSubject = nil
                            manualBrowseEpisodes = []
                        }
                        ForEach(manualBrowseEpisodes, id: \.mediaId) { item in
                            HStack {
                                Button {
                                    rememberAndPlay(item)
                                    if container.appSettingsState.snapshot.videoScaffold.hideSelectorOnSelect {
                                        if landscapePage == .source { dismissLandscapeMenu() }
                                        activePlayerMenu = nil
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
                                sourceDownloadControl(item, standalone: true)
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

    private var playerToolsBody: some View {
        List {
            Section {
                Button {
                    activePlayerMenu = .settings
                } label: {
                    Label(ActivePlayerMenu.settings.title, systemImage: "slider.horizontal.3")
                }
            }

            Section(AniL10n.string(forKey: "player_screen_tools", fallback: "Viewing tools")) {
                Button {
                    activePlayerMenu = nil
                    withAnimation(.easeInOut(duration: 0.2)) { isGestureLocked = true }
                    scheduleControlsAutoHide()
                } label: {
                    Label(AniL10n.string(forKey: "player_lock_controls", fallback: "Lock controls"), systemImage: "lock")
                }
                #if canImport(UIKit)
                if playerController.isPictureInPictureSupported {
                    Button {
                        activePlayerMenu = nil
                        playerController.startPictureInPicture()
                        scheduleControlsAutoHide()
                    } label: {
                        Label(AniL10n.string(forKey: "player_picture_in_picture", fallback: "Picture in Picture"), systemImage: "pip.enter")
                    }
                }
                if playerController.activeEngine == .avPlayer {
                    HStack {
                        Label("AirPlay", systemImage: "airplayvideo")
                        Spacer()
                        EpisodeAirPlayPicker()
                            .frame(width: 44, height: 44)
                    }
                }
                Button {
                    activePlayerMenu = nil
                    Task { await takeScreenshot() }
                } label: {
                    Label(AniL10n.string(forKey: "player_capture_frame", fallback: "Capture video frame"), systemImage: "camera")
                }
                #endif
            }

            Section {
                if !isLocalVideoMode, currentEpisodeID > 0 {
                    Button {
                        activePlayerMenu = nil
                        startDanmakuLoad(overrideDandanplayEpisodeID: nil)
                    } label: {
                        Label(AniL10n.string(forKey: "player_reload_danmaku", fallback: "Reload danmaku"), systemImage: "captions.bubble")
                    }
                }
                if container.appSettingsState.snapshot.watchTogether.enabled {
                    Button {
                        activePlayerMenu = .watchTogether
                    } label: {
                        Label(ActivePlayerMenu.watchTogether.title, systemImage: "person.2")
                    }
                }
                if !isLocalVideoMode {
                    Button {
                        activePlayerMenu = nil
                        showLocalVideoImporter = true
                    } label: {
                        Label(AniL10n.string(forKey: "player_open_local_video", fallback: "Open a local video"), systemImage: "folder")
                    }
                }
            }
        }
        .listStyle(.insetGrouped)
    }

    private var playerSettingsBody: some View {
        Form {
            Section("播放") {
                let minSpeed = Double(container.appSettingsState.snapshot.videoScaffold.minPlaybackSpeed)
                let maxSpeed = max(minSpeed + 0.25, Double(container.appSettingsState.snapshot.videoScaffold.maxPlaybackSpeed))
                HStack {
                    Text("倍速")
                    Spacer()
                    Text(playbackRateLabel(playerController.playbackSpeed))
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                }
                Slider(value: $playerController.playbackSpeed, in: Float(minSpeed)...Float(maxSpeed), step: 0.25)

                Picker("画面比例", selection: $playerController.aspectMode) {
                    Text("适配").tag(0)
                    Text("拉伸").tag(1)
                    Text("裁剪").tag(2)
                }
                .pickerStyle(.segmented)

                Picker("Anime4K 画面增强", selection: $playerController.enhancementMode) {
                    Text("关闭").tag(0)
                    Text("性能 (CNN-S)").tag(1)
                    Text("画质 (CNN-M + 2x)").tag(2)
                }
                .pickerStyle(.menu)
            }

            if !playerController.audioTracks.isEmpty || !playerController.subtitleTracks.isEmpty {
                Section("音轨与字幕") {
                    ForEach(playerController.audioTracks) { track in
                        Button {
                            Task { await playerController.selectAudioTrack(id: track.id) }
                        } label: {
                            HStack {
                                Text("音轨：\(track.displayName)")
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
                                Text("字幕：\(track.displayName)")
                                Spacer()
                                if track.isSelected { Image(systemName: "checkmark") }
                            }
                        }
                    }
                }
            }

            Section("弹幕") {
                Toggle("显示弹幕", isOn: $isDanmakuDisplayEnabled)
                Toggle("自动加载弹幕", isOn: $isDanmakuAutoLoadEnabled)
                Toggle("顶部弹幕", isOn: Binding(
                    get: { danmakuEngine.config.enableTop },
                    set: { danmakuEngine.config.enableTop = $0 }
                ))
                Toggle("底部弹幕", isOn: Binding(
                    get: { danmakuEngine.config.enableBottom },
                    set: { danmakuEngine.config.enableBottom = $0 }
                ))
                Stepper("时间偏移：\(danmakuEngine.timeShiftMillis / 1000) 秒") {
                    danmakuEngine.timeShiftMillis += 1_000
                } onDecrement: {
                    danmakuEngine.timeShiftMillis -= 1_000
                }
            }
        }
    }

    private var playerSettingsSheet: some View {
        NavigationStack {
            playerSettingsBody
                .navigationTitle(ActivePlayerMenu.settings.title)
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button("完成") { activePlayerMenu = nil }
                    }
                }
        }
    }

    private var episodeListBody: some View {
        let allEpisodes = subject?.episodes ?? []
        let mainEpisodes = allEpisodes.filter { $0.type == .main }
        let orderedEpisodes = mainEpisodes.isEmpty ? allEpisodes : (mainEpisodes + allEpisodes.filter { $0.type != .main })
        return List(orderedEpisodes, id: \.episodeId) { ep in
            let isCurrent = Int(ep.episodeId) == currentEpisodeID
            let thumbURL = ep.imageMedium ?? ep.imageLarge ?? subject?.imageLarge
            Button {
                switchEpisode(to: Int(ep.episodeId))
                activePlayerMenu = nil
            } label: {
                HStack(spacing: 12) {
                    Color.secondary.opacity(0.14)
                        .frame(width: 96, height: 54)
                        .overlay {
                            if let thumbURL {
                                AniAsyncImage(urlString: thumbURL, contentMode: .fill)
                            }
                        }
                        .clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                    VStack(alignment: .leading, spacing: 3) {
                        Text(ep.type == .main ? "第 \(ep.sort) 话" : "\(ep.type.rawValue) \(ep.sort)")
                            .font(.subheadline.weight(.semibold))
                            .foregroundStyle(isCurrent ? Color.accentColor : .primary)
                        Text(ep.nameCn.isEmpty ? ep.name : ep.nameCn)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(2)
                    }
                    Spacer()
                    if isCurrent {
                        Image(systemName: "waveform")
                            .foregroundStyle(Color.accentColor)
                    } else if ep.collectionType == .done {
                        Image(systemName: "checkmark.circle.fill")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
    }

    private var episodeListSheet: some View {
        NavigationStack {
            episodeListBody
                .navigationTitle("选集")
                #if os(iOS)
                .navigationBarTitleDisplayMode(.inline)
                #endif
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button("关闭") { activePlayerMenu = nil }
                    }
                }
        }
    }

    // MARK: - Data Loading, Media Fetching & Stream Resolution

    private func loadLocalVideoContext(url: URL, title: String) {
        playbackSession.reset()
        sourceIsRestricted = false
        retryingWithAVPlayer = false
        resetSearchDecision()
        captchaTimeoutTask?.cancel()
        activeCaptchaContext = nil
        fetchTask?.cancel()
        isFetchingSources = false
        hasAutoMarkedWatched = false
        lastSavedProgressSeconds = 0
        selectedMedia = nil
        candidateMatches = []
        triggeredSkipRulesMs = []
        didSkipTimedIntro = false
        didSkipTimedOutro = false
        activeSkipPromptRuleMs = nil
        statusBanner = nil

        releaseSecurityScopedAccess()
        hasSecurityScopedAccess = url.isFileURL ? url.startAccessingSecurityScopedResource() : false

        let settings = container.appSettingsState.snapshot
        danmakuEngine.config = settings.danmaku
        isDanmakuDisplayEnabled = settings.danmaku.enabled
        isDanmakuAutoLoadEnabled = settings.danmaku.autoLoad
        danmakuEngine.updateRegexFilters(settings.danmakuRegexFilters)
        playerController.playbackSpeed = settings.videoScaffold.playbackSpeed
        playerController.setBackgroundAudioEnabled(settings.videoScaffold.backgroundBehavior == .backgroundAudio)
        applySubtitlePreferences()
        playerController.enhancementMode = settings.videoScaffold.videoEnhancementDefaultMode.rawValue
        playerController.updateNowPlayingMetadata(title: title, subtitle: url.lastPathComponent)
        installPlayerCallbacks(advanceEpisode: false)
        let token = playerController.load(url: url, resumeAtSeconds: nil)
        playbackSession.attachPlayer(token: token)
    }

    private func releaseSecurityScopedAccess() {
        if hasSecurityScopedAccess, let url = activeLocalVideoURL {
            url.stopAccessingSecurityScopedResource()
        }
        hasSecurityScopedAccess = false
    }

    private func loadEpisodeContext() async {
        let ownerID = container.playbackOwnerID
        playbackOwnerID = ownerID
        searchStartedAt = Date()
        let episodeID = currentEpisodeID
        resetSearchDecision()
        sourceIsRestricted = false
        retryingWithAVPlayer = false
        autoSkipRuleTimesMs = []
        isFetchingSources = false
        sourceFetchStates = [:]
        playbackSession.reset()
        fetchTask?.cancel()
        danmakuTask?.cancel()
        captchaTimeoutTask?.cancel()
        activeCaptchaContext = nil
        hasAutoMarkedWatched = false
        lastSavedProgressSeconds = 0
        selectedMedia = nil
        candidateMatches = []
        triggeredSkipRulesMs = []
        didSkipTimedIntro = false
        didSkipTimedOutro = false
        activeSkipPromptRuleMs = nil
        statusBanner = nil
        danmakuCount = 0
        danmakuAniCount = 0
        danmakuDandanplayCount = 0

        let settings = container.appSettingsState.snapshot
        danmakuEngine.config = settings.danmaku
        isDanmakuDisplayEnabled = settings.danmaku.enabled
        isDanmakuAutoLoadEnabled = settings.danmaku.autoLoad
        danmakuEngine.updateRegexFilters(settings.danmakuRegexFilters)
        playerController.playbackSpeed = settings.videoScaffold.playbackSpeed
        playerController.setBackgroundAudioEnabled(settings.videoScaffold.backgroundBehavior == .backgroundAudio)
        applySubtitlePreferences()
        playerController.enhancementMode = settings.videoScaffold.videoEnhancementDefaultMode.rawValue

        async let history = try? container.playbackHistoryRepository.record(forEpisodeID: Int64(episodeID), ownerID: ownerID)
        async let skipRulesTask = try? container.api.episodes.getAutoSkipRules(episodeId: Int64(episodeID))
        let manager = container.mediaSourceManager
        async let sourceList = manager.activeMediaSources()
        async let sync: Void = manager.syncAllSubscriptions(force: false)
        if initialSubjectID > 0 && subject == nil {
            let loaded = try? await container.api.subjects.getSubject(subjectId: Int64(initialSubjectID))
            guard !Task.isCancelled, episodeID == currentEpisodeID else { return }
            subject = loaded
        }
        let savedPosition = await history
        guard !Task.isCancelled, episodeID == currentEpisodeID else { return }
        if let saved = savedPosition {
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

        if let subject {
            let subjTitle = subject.nameCn.isEmpty ? subject.name : subject.nameCn
            let epSubtitle = currentEpisode.map { "第 \($0.sort) 话 \($0.nameCn.isEmpty ? $0.name : $0.nameCn)" }
            playerController.updateNowPlayingMetadata(title: subjTitle, subtitle: epSubtitle)
        }

        // Launch progressive automatic danmaku loading (non-blocking) when enabled.
        if settings.danmaku.autoLoad {
            startDanmakuLoad(overrideDandanplayEpisodeID: nil)
        } else {
            danmakuStatusText = "自动加载已关闭，可手动加载弹幕"
            danmakuEngine.setTimeline([], currentPlayTimeMs: 0, preserveActive: false)
        }

        let installed = await sourceList
        guard !Task.isCancelled, episodeID == currentEpisodeID else { return }
        activeSources = installed

        installPlayerCallbacks(advanceEpisode: true)
        startMediaFetch(autoSelect: true)
        // First installation can have only the offline source until subscriptions arrive.
        if !installed.contains(where: { $0.kind != .localCache }) {
            await sync
            let refreshed = await manager.activeMediaSources()
            guard !Task.isCancelled, episodeID == currentEpisodeID else { return }
            if refreshed.contains(where: { $0.kind != .localCache }) {
                activeSources = refreshed
                startMediaFetch(autoSelect: selectedMedia == nil)
            }
        }
        let rules = await skipRulesTask
        guard !Task.isCancelled, episodeID == currentEpisodeID else { return }
        autoSkipRuleTimesMs = rules?.rules.map(\.timeMs).sorted() ?? []
    }

    private var sourceSearchNames: [String] {
        var names: [String] = []
        if let cn = subject?.nameCn, !cn.isEmpty { names.append(cn) }
        if let raw = subject?.name, !raw.isEmpty, !names.contains(raw) { names.append(raw) }
        return names
    }

    private func startMediaFetch(autoSelect: Bool) {
        fetchTask?.cancel()
        isFetchingSources = false
        let names = sourceSearchNames
        guard let ep = currentEpisode, !names.isEmpty else { return }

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

        let episodeID = currentEpisodeID
        let owner = playbackOwnerID
        let discovery = container.mediaSourceManager.discovery
        isFetchingSources = true
        if autoSelect { startStartupDeadline() }
        fetchTask = Task {
            let perSubjectRemembered = try? await container.preferredWebMediaSourceRepository.preferredSourceID(forSubjectID: subjectIDInt64)
            let stats = settings.learnSourceQuality ? await discovery.statistics() : [:]
            guard !Task.isCancelled, episodeID == currentEpisodeID else { return }
            let effectiveRemembered = perSubjectRemembered ?? settings.lastSelectedSourceID
            rememberedSourceID = effectiveRemembered

            // Default prioritize online sources (`.web`), while still remembering user's last selected source.
            let prefs = MediaSelectionPreferences(
                preferredKind: .web,
                preferredSourceID: effectiveRemembered,
                preferredAlliance: settings.preferredAlliance,
                preferredResolution: settings.preferredResolution,
                preferredSubtitleLanguage: settings.preferredSubtitleLanguage
            )
            let fetcher = MediaFetcher(sources: sourcesSnapshot, enableBitTorrentSources: enableBT)
            let startTime = Date()
            var didAutoSelect = !autoSelect

            var loggedFirstMatch = false
            var rankedCount = -1
            var available: [MediaMatch] = []
            for await snapshot in await fetcher.fetchStream(
                query: request, discovery: discovery, owner: owner, remembered: effectiveRemembered,
                useCache: settings.cacheEpisodeLists, refresh: !autoSelect,
                learn: settings.learnSourceQuality, deduplicate: settings.deduplicateSources, concurrency: settings.searchConcurrency
            ) {
                guard !Task.isCancelled, episodeID == currentEpisodeID else { return }
                sourceFetchStates = snapshot.statesBySourceID
                let now = Date()
                let elapsed = now.timeIntervalSince(startTime)
                // A fetch publishes immutable additions and state-only updates for empty or completed sources.
                if rankedCount != snapshot.cumulativeMatches.count {
                    rankedCount = snapshot.cumulativeMatches.count
                    let ranked = MediaSelectorAlgorithm.filterAndSort(
                        matches: snapshot.cumulativeMatches, request: request, preferences: prefs,
                        includeUnmatched: false, performance: stats
                    )
                    available = ranked.filter { stats[$0.media.mediaSourceId]?.cooling(at: now) != true }
                    let delayed = ranked.filter { stats[$0.media.mediaSourceId]?.cooling(at: now) == true }
                    candidateMatches = available + delayed
                }
                if !loggedFirstMatch, !candidateMatches.isEmpty {
                    loggedFirstMatch = true
                    playbackLog.info("首个匹配 ms=\(Int(elapsed * 1000)) cachedSources=\(snapshot.cacheHits)")
                }
                if snapshot.hasCompleted { isFetchingSources = false }
                if switchWait != .none { resumeAutomaticSelection() }

                if !didAutoSelect, selectedMedia == nil, currentSelectionMode == .automatic, playbackPhase == .idle {
                    let localPending = sourcesSnapshot.contains {
                        $0.kind == .localCache && snapshot.statesBySourceID[$0.mediaSourceId] == .working
                    }
                    if localPending && elapsed < 0.8 { continue }
                    let hasWeb = available.contains { $0.media.kind == .web && $0.kind == .exact }
                    let eligible = !hasWeb && (snapshot.hasCompleted || elapsed >= 2) ? candidateMatches : available
                    if let chosen = MediaSelectorAlgorithm.selectAutomatically(
                        rankedMatches: eligible,
                        rememberedWebSourceID: effectiveRemembered,
                        elapsedSeconds: elapsed,
                        fetchCompleted: snapshot.hasCompleted,
                        fastStart: settings.fastStart,
                        hasCachedCatalog: snapshot.cacheHits > 0
                    ) {
                        didAutoSelect = true
                        startResolveAndPlay(chosen.media, mode: .automatic, reason: "auto_select")
                    }
                }

                if snapshot.hasCompleted {
                    if candidateMatches.isEmpty && selectedMedia == nil && playbackPhase == .idle {
                        stopStartupDeadline()
                        statusBanner = "暂无匹配源"
                    }
                }
            }
            if !Task.isCancelled && episodeID == currentEpisodeID { isFetchingSources = false }
        }
    }

    private func rememberAndPlay(_ media: AniMediaItem) {
        if let retryAvailableAt, retryAvailableAt > Date(), media.mediaSourceId == selectedMedia?.mediaSourceId {
            return
        }
        resetSearchDecision()
        startResolveAndPlay(media, mode: .manual, reason: "manual_select")
    }

    private func rememberPlayingSource(_ media: AniMediaItem) {
        guard media.kind != .localCache else { return }
        let sourceID = media.mediaSourceId
        rememberedSourceID = sourceID
        if effectiveSubjectID > 0 {
            let sid = Int64(effectiveSubjectID)
            Task {
                try? await container.preferredWebMediaSourceRepository.setPreferredSourceID(sourceID, forSubjectID: sid)
            }
        }
        let kindRaw = media.kind == .bitTorrent ? MediaSourceKind.bitTorrent.rawValue : MediaSourceKind.web.rawValue
        let alliance = media.properties.alliance
        Task {
            await container.appSettingsState.update {
                $0.mediaSelector.lastSelectedSourceID = sourceID
                $0.mediaSelector.preferredSourceKind = kindRaw
                if !alliance.isEmpty {
                    $0.mediaSelector.preferredAlliance = alliance
                }
            }
        }
    }

    private var playbackLog: AniLogger {
        AniLogger(category: "Playback", fileWriter: container.logWriter)
    }

    private func redactedURLSummary(_ url: URL) -> String {
        let scheme = url.scheme ?? "unknown"
        let host = url.host ?? "local"
        let ext = url.pathExtension
        return ext.isEmpty ? "\(scheme)://\(host)" : "\(scheme)://\(host)/*.\(ext)"
    }

    private func commitResolvedStreamToPlayer(
        requestID: UInt64,
        media: AniMediaItem,
        mode: PlaybackSession.Mode,
        url: URL,
        headers: [String: String] = [:],
        resumeAt: Double?,
        banner: String?,
        startedAt: Date
    ) {
        guard requestID == currentPlaybackRequestID else {
            playbackLog.debug("忽略过期解析成功结果 req=#\(requestID) current=#\(currentPlaybackRequestID) source=\(media.mediaSourceId)")
            return
        }
        captchaTimeoutTask?.cancel()
        captchaTimeoutTask = nil
        activeCaptchaContext = nil

        let prev = playbackPhase
        let elapsedMs = Int(Date().timeIntervalSince(startedAt) * 1000)
        statusBanner = banner
        let token = playerController.load(url: url, headers: headers, resumeAtSeconds: resumeAt)
        let recovery = media.kind == .web && playerController.activeEngine == .mpv
            ? PlaybackRecovery(url: url, headers: headers, resumeAt: resumeAt) : nil
        playbackSession.attachPlayer(token: token, recovery: recovery)
        playbackLog.info(
            "视频地址解析成功 req=#\(requestID) load=#\(token) source=\(media.mediaSourceId) mode=\(mode.rawValue) engine=\(playerController.activeEngine.rawValue) phase=\(prev.rawValue)->preparingPlayer elapsedMs=\(elapsedMs) stream=\(redactedURLSummary(url))"
        )
    }

    private func verificationUserAgent(_ item: AniMediaItem) -> String? {
        guard case .webVideo(_, let headers, _) = item.download else { return nil }
        return headers.first { $0.key.lowercased() == "user-agent" }?.value
    }

    private func notePerformance(_ event: SourcePerformance.Event, media: AniMediaItem?) {
        guard let media, media.kind == .web else { return }
        let discovery = container.mediaSourceManager.discovery
        let learn = container.appSettingsState.snapshot.mediaSelector.learnSourceQuality
        let sid = effectiveSubjectID
        let owner = playbackOwnerID
        Task {
            await discovery.record(event, sourceID: media.mediaSourceId, subjectID: sid, owner: owner, learn: learn)
        }
    }

    private func resetSearchDecision() {
        retryAvailableAt = nil
        stopStartupDeadline()
        routeHistory = PlaybackRouteHistory()
        preloadTask?.cancel()
        preloadTask = nil
        alternativeDelay?.cancel()
        alternativeDelay = nil
        verificationFallback = VerificationFallback()
        switchWait = .none
        resolvingSince = nil
    }

    private func stopStartupDeadline() {
        startupDeadlineTask?.cancel()
        startupDeadlineTask = nil
    }

    /// Each explicit selection owns one foreground budget across all its online attempts.
    private func startStartupDeadline() {
        guard startupDeadlineTask == nil else { return }
        let episode = currentEpisodeID
        startupDeadlineTask = Task { @MainActor in
            var budget = PlaybackSession.StartupBudget()
            while true {
                do { try await Task.sleep(for: .seconds(1)) } catch { return }
                guard !Task.isCancelled, episode == currentEpisodeID, !isLocalVideoMode else { return }
                switch budget.tick(phase: playbackPhase, status: playerController.status,
                                   active: scenePhase == .active && !isScrubbingProgress,
                                   waitingForAlternative: switchWait != .none) {
                case .pending: continue
                case .finished:
                    startupDeadlineTask = nil
                    return
                case .expired:
                    if playbackPhase == .failed, switchWait != .none {
                        // Preserve the failed source's message and any active Retry-After deadline.
                        completeAutomaticSelection()
                        return
                    }
                    playbackLog.warning("起播超时 req=#\(currentPlaybackRequestID) mode=\(currentSelectionMode.rawValue) attempts=\(routeHistory.count)")
                    resetSearchDecision()
                    playbackSession.expireSelection()
                    playerController.stop(preservingMetadata: true)
                    statusBanner = AniL10n.string(forKey: "player_routes_timeout")
                    return
                }
            }
        }
    }

    private var allowsSourceSwitch: Bool {
        let settings = container.appSettingsState.snapshot.videoScaffold
        return currentSelectionMode.allowsSourceSwitch(enabled: settings.autoSwitchMediaOnPlayerError,
                                                       manualLock: settings.lockManualSourceSelection)
    }

    private var nextAutomaticCandidate: AniMediaItem? {
        PlaybackRoutes.next(after: selectedMedia, matches: candidateMatches,
                            tried: attemptedAutoSwitchMediaIDs, verification: verificationFallback,
                            exactOnly: true, history: routeHistory)
    }

    private func finishWaitingForMatches() {
        switchWait = .none
        stopStartupDeadline()
        alternativeDelay?.cancel()
        alternativeDelay = nil
    }

    /// A pending challenge gets a short grace period. Other failures can use later search results.
    private func resumeAutomaticSelection(deadline: Bool = false) {
        guard switchWait != .none, playbackPhase == .failed, activeCaptchaContext == nil else { return }
        guard allowsSourceSwitch else {
            finishWaitingForMatches()
            return
        }
        let challenge = verificationFallback.pending != nil
        if let candidate = nextAutomaticCandidate {
            startResolveAndPlay(candidate, mode: .automatic, reason: challenge ? "verification_alternative" : "auto_switch")
            return
        }
        let pending = isFetchingSources && activeSources.contains { source in
            guard source.kind != .bitTorrent else { return false }
            let state = sourceFetchStates[source.mediaSourceId]
            return state == .working || state == .idle
        }
        switchWait = routeHistory.waitForMatches(searching: pending, verificationPending: challenge,
                                                 graceElapsed: deadline || switchWait == .listening)
        if switchWait == .listening { return }
        if switchWait == .grace {
            startStartupDeadline()
            guard alternativeDelay == nil else { return }
            let request = currentPlaybackRequestID
            alternativeDelay = Task { @MainActor in
                do { try await Task.sleep(for: .seconds(2)) } catch { return }
                guard !Task.isCancelled, request == currentPlaybackRequestID else { return }
                resumeAutomaticSelection(deadline: true)
            }
            return
        }
        completeAutomaticSelection()
    }

    private func completeAutomaticSelection() {
        finishWaitingForMatches()
        if let prompt = verificationFallback.takePrompt() {
            selectedMedia = prompt.media
            presentCaptchaChallenge(requestID: currentPlaybackRequestID, media: prompt.media,
                                    mode: .automatic, challengeURL: prompt.url, trigger: "no_alternative")
        } else {
            playbackLog.info("自动换源结束 req=#\(currentPlaybackRequestID) attempts=\(routeHistory.count)")
        }
    }

    private func handleVerification(_ url: URL, for media: AniMediaItem, mode: PlaybackSession.Mode,
                                    requestID: UInt64, retry: Bool) {
        notePerformance(.verification, media: media)
        let settings = container.appSettingsState.snapshot
        if retry || (mode == .automatic && verificationFallback.prompted) {
            stopStartupDeadline()
            playbackSession.move(to: .failed)
            statusBanner = AniL10n.string(forKey: "source_repeat")
            return
        }
        guard mode == .automatic, settings.mediaSelector.deferVerification,
              settings.videoScaffold.autoSwitchMediaOnPlayerError else {
            presentCaptchaChallenge(requestID: requestID, media: media, mode: mode,
                                    challengeURL: url, trigger: "extractor_detected")
            return
        }
        verificationFallback.deferChallenge(media, url: url)
        playbackLog.info("暂存验证 req=#\(requestID) source=\(media.mediaSourceId) candidates=\(candidateMatches.count)")
        playbackSession.move(to: .failed)
        switchWait = .grace
        resumeAutomaticSelection()
    }

    private func presentCaptchaChallenge(
        requestID: UInt64,
        media: AniMediaItem,
        mode: PlaybackSession.Mode,
        challengeURL: URL,
        trigger: String
    ) {
        guard requestID == currentPlaybackRequestID else {
            playbackLog.debug("忽略过期验证触发 req=#\(requestID) current=#\(currentPlaybackRequestID) source=\(media.mediaSourceId)")
            return
        }
        playbackSession.cancelResolution()
        retryAvailableAt = nil
        stopStartupDeadline()
        switchWait = .none
        alternativeDelay?.cancel()
        alternativeDelay = nil
        captchaTimeoutTask?.cancel()

        let prev = playbackPhase
        playbackSession.move(to: .awaitingCaptcha)
        let context = CaptchaChallengeContext(requestID: requestID, media: media, mode: mode, url: challengeURL)
        notePerformance(.prompt, media: media)
        activeCaptchaContext = context
        statusBanner = "需要完成人机验证，验证期间不会自动换源"

        let waitSeconds = max(30, min(container.appSettingsState.snapshot.videoScaffold.captchaTimeoutSeconds, 600))
        playbackLog.warning(
            "进入等待验证 req=#\(requestID) source=\(media.mediaSourceId) mode=\(mode.rawValue) phase=\(prev.rawValue)->awaitingCaptcha trigger=\(trigger) timeoutSec=\(waitSeconds) host=\(challengeURL.host ?? "-")"
        )

        captchaTimeoutTask = Task { @MainActor in
            try? await Task.sleep(for: .seconds(waitSeconds))
            guard !Task.isCancelled else { return }
            handleCaptchaTimedOut(context)
        }
    }

    private func handleCaptchaCompleted(_ context: CaptchaChallengeContext) {
        guard activeCaptchaContext?.id == context.id else { return }
        captchaTimeoutTask?.cancel()
        captchaTimeoutTask = nil
        activeCaptchaContext = nil

        guard context.requestID == currentPlaybackRequestID else {
            playbackLog.debug("忽略过期验证完成回调 req=#\(context.requestID) current=#\(currentPlaybackRequestID)")
            return
        }
        playbackLog.info(
            "验证完成，重建解析期限 req=#\(context.requestID) source=\(context.media.mediaSourceId) mode=\(context.mode.rawValue)"
        )
        startResolveAndPlay(context.media, mode: context.mode, reason: "captcha_completed")
    }

    private func handleCaptchaCancelled(_ context: CaptchaChallengeContext) {
        guard activeCaptchaContext?.id == context.id else { return }
        captchaTimeoutTask?.cancel()
        captchaTimeoutTask = nil
        activeCaptchaContext = nil

        guard context.requestID == currentPlaybackRequestID else { return }
        let prev = playbackPhase
        playbackSession.move(to: .cancelled)
        statusBanner = "已取消验证"
        playbackLog.info(
            "用户取消验证 req=#\(context.requestID) source=\(context.media.mediaSourceId) mode=\(context.mode.rawValue) phase=\(prev.rawValue)->cancelled"
        )
    }

    private func handleCaptchaTimedOut(_ context: CaptchaChallengeContext) {
        captchaTimeoutTask = nil
        guard context.requestID == currentPlaybackRequestID, playbackPhase == .awaitingCaptcha else {
            return
        }
        activeCaptchaContext = nil
        let prev = playbackPhase
        playbackSession.move(to: .failed)
        statusBanner = "验证等待已超时，请重试或手动切换片源"
        playbackLog.warning(
            "验证等待超时 req=#\(context.requestID) source=\(context.media.mediaSourceId) mode=\(context.mode.rawValue) phase=\(prev.rawValue)->failed"
        )
        handleFailureAutoSwitchIfAllowed(
            forRequestID: context.requestID,
            failedMedia: context.media,
            mode: context.mode,
            reason: "captcha_timeout"
        )
    }

    private func resolvePlayback(_ primary: AniMediaItem, sources: [any MediaSource], request: UInt64,
                                 mode: PlaybackSession.Mode, reason: String) async throws -> (AniMediaItem, ExtractedWebVideo) {
        let settings = container.appSettingsState.snapshot
        let automatic = mode == .automatic && settings.videoScaffold.autoSwitchMediaOnPlayerError
            && reason != "captcha_completed" && reason != "manual_retry" && primary.kind == .web
        var alternative: (@MainActor @Sendable () -> AniMediaItem?)?
        if automatic && settings.mediaSelector.fastStart && settings.mediaSelector.parallelResolution {
            alternative = { @MainActor in
                guard request == currentPlaybackRequestID, playbackPhase == .resolving else { return nil }
                return PlaybackRoutes.next(after: primary, matches: candidateMatches.filter { $0.media.kind == .web },
                                           tried: attemptedAutoSwitchMediaIDs, verification: verificationFallback,
                                           exactOnly: true, history: routeHistory)
            }
        }
        let attempts = try await PlaybackRoutes.race(primary, alternative: alternative) { item in
            await OnlinePlayback.resolveAttempt(item, sources: sources, refresh: reason == "manual_retry")
        }
        try Task.checkCancellation()
        guard request == currentPlaybackRequestID, playbackPhase == .resolving else { throw CancellationError() }
        let success = attempts.first { if case .success = $0.result { true } else { false } }
        let challenge = attempts.first { if case .failure(WebVideoExtractionError.captchaRequired(_)) = $0.result { true } else { false } }
        guard let chosen = success ?? challenge ?? attempts.first(where: { $0.media == primary }) ?? attempts.first else {
            throw CancellationError()
        }
        for attempt in attempts {
            let item = attempt.media
            playbackSession.noteAttempt(item.mediaId)
            routeHistory.record(item)
            let summary = "req=#\(request) source=\(item.mediaSourceId) \(attempt.timings.summary)"
            if case .failure(let error) = attempt.result {
                if let limit = MediaRateLimit.matching(error) {
                    routeHistory.blockSource(item.mediaSourceId)
                    playbackLog.warning("线路请求受限 \(summary) http=429 waitSeconds=\(limit.seconds)")
                    continue
                }
                if case WebVideoExtractionError.regionRestricted = error {
                    routeHistory.blockSource(item.mediaSourceId)
                }
                playbackLog.error("线路解析失败 \(summary) code=\((error as NSError).code)")
                if item != chosen.media {
                    if case WebVideoExtractionError.captchaRequired(let url) = error {
                        if success != nil, settings.mediaSelector.deferVerification {
                            verificationFallback.deferChallenge(item, url: url)
                        }
                        notePerformance(.verification, media: item)
                    } else if item.mediaSourceId != chosen.media.mediaSourceId {
                        notePerformance(.failed, media: item)
                    }
                }
            } else {
                playbackLog.info("线路解析成功 \(summary)")
            }
        }
        selectedMedia = chosen.media
        if chosen.media != primary {
            resolvingSince = Date().addingTimeInterval(-Double(chosen.timings.elapsed) / 1000)
        }
        return (chosen.media, try chosen.result.get())
    }

    /// Refresh just the current site's episode metadata, without opening a player or verification UI.
    private func warmNextEpisodeIfNeeded() {
        #if canImport(Network)
        let options = container.appSettingsState.snapshot.mediaSelector
        guard options.preloadOnWiFi, options.cacheEpisodeLists, preloadTask == nil,
              !isLocalVideoMode, playbackPhase == .playing, playerController.isPlaying,
              !isFetchingSources, let subject, let media = selectedMedia,
              let index = subject.episodes.firstIndex(where: { Int($0.episodeId) == currentEpisodeID }),
              subject.episodes.indices.contains(index + 1),
              let source = activeSources.first(where: { $0.mediaSourceId == media.mediaSourceId }),
              source is SelectorMediaSource || source is JsonApiMediaSource else { return }
        let next = subject.episodes[index + 1]
        let query = MediaFetchRequest(subjectId: effectiveSubjectID, subjectNames: sourceSearchNames,
                                      episodeSort: next.sort, episodeEp: next.ep,
                                      episodeName: next.nameCn.isEmpty ? next.name : next.nameCn)
        let discovery = container.mediaSourceManager.discovery
        let owner = playbackOwnerID
        preloadTask = Task(priority: .utility) {
            let monitor = NWPathMonitor()
            let updates = AsyncStream<Bool> { continuation in
                monitor.pathUpdateHandler = { path in
                    continuation.yield(path.status == .satisfied && path.usesInterfaceType(.wifi) &&
                                       !path.isExpensive && !path.isConstrained)
                    continuation.finish()
                }
                monitor.start(queue: DispatchQueue.global(qos: .utility))
            }
            defer { monitor.cancel() }
            for await allowed in updates {
                guard allowed, !Task.isCancelled, scenePhase == .active else { return }
                await discovery.preloadIfMissing(source: source, query: query, owner: owner)
            }
        }
        #endif
    }

    private func startResolveAndPlay(
        _ media: AniMediaItem,
        mode: PlaybackSession.Mode = .automatic,
        reason: String = "play"
    ) {
        retryAvailableAt = nil
        if reason == "manual_retry" || mode == .manual { searchStartedAt = Date() }
        if reason == "manual_retry" { resetSearchDecision() }
        if media.kind == .web {
            startStartupDeadline()
        } else {
            stopStartupDeadline()
        }
        sourceIsRestricted = false
        retryingWithAVPlayer = false
        routeHistory.record(media)
        alternativeDelay?.cancel()
        alternativeDelay = nil
        switchWait = .none
        preloadTask?.cancel()
        preloadTask = nil
        let prevPhase = playbackPhase
        let resumeAt = playbackSession.resumePosition ?? pendingResumeSeconds
        let requestID = playbackSession.begin(mode, mediaID: media.mediaId,
                                              resetAttempts: reason == "manual_select" || reason == "manual_retry")
        captchaTimeoutTask?.cancel()
        captchaTimeoutTask = nil
        activeCaptchaContext = nil
        playerController.stop(preservingMetadata: true)
        selectedMedia = media
        statusBanner = "正在准备 \(media.properties.alliance)..."

        let startedAt = Date()
        resolvingSince = startedAt
        playbackLog.info(
            "开始解析 req=#\(requestID) source=\(media.mediaSourceId) alliance=\(media.properties.alliance) mode=\(mode.rawValue) reason=\(reason) phase=\(prevPhase.rawValue)->resolving"
        )

        let currentSources = activeSources
        let hlsMode = container.appSettingsState.snapshot.videoScaffold.hlsAdFilteringMode

        playbackSession.runResolution {
            do {
                switch media.download {
                case .localFile(let path, _, _):
                    guard !Task.isCancelled, requestID == currentPlaybackRequestID else { return }
                    commitResolvedStreamToPlayer(
                        requestID: requestID,
                        media: media,
                        mode: mode,
                        url: URL(fileURLWithPath: path),
                        resumeAt: resumeAt,
                        banner: "正在播放离线缓存",
                        startedAt: startedAt
                    )

                case .httpStreaming, .webVideo:
                    if case .webVideo = media.download {
                        statusBanner = "正在解析视频流..."
                    }
                    let (resolvedMedia, stream) = try await resolvePlayback(media, sources: currentSources,
                                                                           request: requestID, mode: mode, reason: reason)
                    guard !Task.isCancelled, requestID == currentPlaybackRequestID else { return }
                    let preparation = StreamTimings()
                    let (finalURL, removedAds) = try await OnlinePlayback.prepare(
                        stream, mediaTags: resolvedMedia.tags, mode: hlsMode, proxy: container.hlsProxyServer,
                        timings: preparation
                    )
                    guard !Task.isCancelled, requestID == currentPlaybackRequestID else { return }
                    if !preparation.snapshot.isEmpty {
                        playbackLog.info("HLS 清单 req=#\(requestID) source=\(resolvedMedia.mediaSourceId) \(preparation.summary) removed=\(removedAds)")
                    }
                    commitResolvedStreamToPlayer(
                        requestID: requestID, media: resolvedMedia, mode: mode, url: finalURL,
                        headers: stream.headers, resumeAt: resumeAt,
                        banner: removedAds > 0 ? "已过滤 \(removedAds) 个 HLS 广告片段" : nil,
                        startedAt: startedAt
                    )

                case .magnetLink, .httpTorrentFile:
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
                            guard !Task.isCancelled, requestID == currentPlaybackRequestID else { return }
                            commitResolvedStreamToPlayer(
                                requestID: requestID,
                                media: media,
                                mode: mode,
                                url: resolved.streamURL,
                                resumeAt: resumeAt,
                                banner: "PikPak 云端直连：\(resolved.fileName)",
                                startedAt: startedAt
                            )
                            return
                        } catch {
                            guard !Task.isCancelled, requestID == currentPlaybackRequestID else { return }
                            playbackLog.warning("PikPak 云播失败 req=#\(requestID)：\(error.localizedDescription)，回退本地 P2P")
                            statusBanner = "PikPak 云播失败（\(error.localizedDescription)），尝试本地 P2P 播放..."
                        }
                    }

                    // Scheme C: Optional qBittorrent NAS handoff
                    var nasFailed = false
                    if btSettings.qbtEnabled && !btSettings.qbtServerURL.isEmpty {
                        guard !Task.isCancelled, requestID == currentPlaybackRequestID else { return }
                        do {
                            try await container.submitTorrentToQBittorrent(media.download)
                        } catch {
                            guard !Task.isCancelled, requestID == currentPlaybackRequestID else { return }
                            nasFailed = true
                            playbackLog.warning("qBittorrent submit failed for request #\(requestID)")
                        }
                    }
                    guard !Task.isCancelled, requestID == currentPlaybackRequestID else { return }

                    // Scheme A: Local Pure-Swift P2P Engine + DHT/BEP 9 + Local HTTP Range Streaming -> In-App MPV
                    statusBanner = nasFailed
                        ? AniL10n.string(forKey: "bt_nas_submit_failed", fallback: "Remote submission failed. Starting the local transfer.")
                        : "正在启动本地 P2P BT 引擎（DHT / BEP 9 元数据解析）..."
                    var session = try await container.torrentEngine.startTorrent(
                        source: media.download,
                        displayName: media.originalTitle,
                        episodeSort: currentEpisode?.sort,
                        maxConnections: btSettings.maxConnections
                    )
                    guard !Task.isCancelled, requestID == currentPlaybackRequestID else { return }

                    var resolvedStreamURL = session.streamURLString.flatMap(URL.init(string:))
                    if resolvedStreamURL == nil {
                        statusBanner = "正在通过 DHT / BEP 9 获取磁力元数据..."
                        if let resolvedSession = await container.torrentEngine.waitForStreamURL(
                            infoHashHex: session.infoHashHex,
                            timeoutSeconds: 25
                        ) {
                            session = resolvedSession
                            resolvedStreamURL = resolvedSession.streamURLString.flatMap(URL.init(string:))
                        }
                    }
                    guard !Task.isCancelled, requestID == currentPlaybackRequestID else { return }

                    if let streamURL = resolvedStreamURL {
                        commitResolvedStreamToPlayer(
                            requestID: requestID,
                            media: media,
                            mode: mode,
                            url: streamURL,
                            resumeAt: resumeAt,
                            banner: "本地 BT 边下边播 · \(session.primaryFileName)（节点 \(session.connectedPeers)）",
                            startedAt: startedAt
                        )
                    } else if let err = session.lastError {
                        playbackSession.move(to: .failed)
                        statusBanner = err
                    } else {
                        playbackSession.move(to: session.state.isActive ? .idle : .failed)
                        statusBanner = AniL10n.string(forKey: "bt_download_queue_notice", fallback: "Open Downloads to view the BitTorrent task or resume it.")
                    }
                }
            } catch is CancellationError {
                playbackLog.info("解析任务取消 req=#\(requestID) source=\(media.mediaSourceId) reason=task_cancelled")
                if requestID == currentPlaybackRequestID && playbackPhase == .resolving {
                    playbackSession.move(to: .cancelled)
                }
                return
            } catch let limit as MediaRateLimit {
                guard !Task.isCancelled, requestID == currentPlaybackRequestID, playbackPhase == .resolving else { return }
                playbackSession.move(to: .failed)
                applyRateLimit(limit)
                handleFailureAutoSwitchIfAllowed(forRequestID: requestID, failedMedia: selectedMedia ?? media,
                                                 mode: mode, reason: "rate_limited")
            } catch let error as WebVideoExtractionError {
                if case .cancelled = error {
                    playbackLog.info("网页解析已取消 req=#\(requestID) source=\(media.mediaSourceId) reason=extractor_cancelled")
                    if requestID == currentPlaybackRequestID && playbackPhase == .resolving {
                        playbackSession.move(to: .cancelled)
                    }
                    return
                }
                guard requestID == currentPlaybackRequestID else {
                    playbackLog.debug("忽略过期网页解析失败 req=#\(requestID) current=#\(currentPlaybackRequestID) source=\(media.mediaSourceId)")
                    return
                }
                if case .captchaRequired(let challengeURL) = error {
                    handleVerification(challengeURL, for: selectedMedia ?? media, mode: mode,
                                       requestID: requestID, retry: reason == "captcha_completed")
                    return
                }
                guard playbackPhase == .resolving else {
                    playbackLog.debug("忽略非解析态网页错误 req=#\(requestID) phase=\(playbackPhase.rawValue)")
                    return
                }
                let elapsedMs = Int(Date().timeIntervalSince(startedAt) * 1000)
                playbackSession.move(to: .failed)
                sourceIsRestricted = error == .regionRestricted
                let failure = sourceIsRestricted ? "region_restricted" : "web_extract_failed"
                playbackLog.error(
                    "解析网页视频流失败 req=#\(requestID) source=\(media.mediaSourceId) mode=\(mode.rawValue) elapsedMs=\(elapsedMs) reason=\(failure) code=\((error as NSError).code)"
                )
                statusBanner = sourceIsRestricted ? error.localizedDescription : "解析视频流失败：\(error.localizedDescription)"
                handleFailureAutoSwitchIfAllowed(
                    forRequestID: requestID,
                    failedMedia: selectedMedia ?? media,
                    mode: mode,
                    reason: failure
                )
            } catch {
                guard !Task.isCancelled, requestID == currentPlaybackRequestID else {
                    playbackLog.debug("忽略过期或已取消的解析异常 req=#\(requestID) current=#\(currentPlaybackRequestID) source=\(media.mediaSourceId)")
                    return
                }
                guard playbackPhase == .resolving else {
                    playbackLog.debug("忽略非解析态异常 req=#\(requestID) phase=\(playbackPhase.rawValue)")
                    return
                }
                let elapsedMs = Int(Date().timeIntervalSince(startedAt) * 1000)
                playbackSession.move(to: .failed)
                playbackLog.error(
                    "解析视频流失败 req=#\(requestID) source=\(media.mediaSourceId) mode=\(mode.rawValue) elapsedMs=\(elapsedMs) code=\((error as NSError).code)"
                )
                statusBanner = "解析视频流失败：\(error.localizedDescription)"
                handleFailureAutoSwitchIfAllowed(
                    forRequestID: requestID,
                    failedMedia: selectedMedia ?? media,
                    mode: mode,
                    reason: "resolve_failed"
                )
            }
        }
    }

    private func applyRateLimit(_ limit: MediaRateLimit) {
        if let selectedMedia { routeHistory.blockSource(selectedMedia.mediaSourceId) }
        retryAvailableAt = limit.retryAt
        statusBanner = String(format: AniL10n.string(forKey: "player_rate_limited"), limit.seconds)
    }

    private func updateRetryCountdown(until deadline: Date) async {
        while !Task.isCancelled, retryAvailableAt == deadline, playbackPhase == .failed {
            let remaining = deadline.timeIntervalSinceNow
            guard remaining > 0 else {
                retryAvailableAt = nil
                statusBanner = AniL10n.string(forKey: "player_retry_available")
                return
            }
            statusBanner = String(format: AniL10n.string(forKey: "player_rate_limited"), Int(ceil(remaining)))
            do { try await Task.sleep(for: .seconds(min(1, remaining))) } catch { return }
        }
    }

    private func handleFailureAutoSwitchIfAllowed(
        forRequestID requestID: UInt64,
        failedMedia: AniMediaItem?,
        mode: PlaybackSession.Mode,
        reason: String
    ) {
        guard requestID == currentPlaybackRequestID else {
            playbackLog.debug("忽略过期自动换源决策 req=#\(requestID) current=#\(currentPlaybackRequestID)")
            return
        }
        guard playbackPhase == .failed else {
            playbackLog.debug("当前阶段非失败态，取消自动换源 req=#\(requestID) phase=\(playbackPhase.rawValue)")
            return
        }

        if reason != "captcha_timeout", retryAvailableAt == nil { notePerformance(.failed, media: failedMedia) }
        let scaffold = container.appSettingsState.snapshot.videoScaffold
        guard mode.allowsSourceSwitch(enabled: scaffold.autoSwitchMediaOnPlayerError,
                                      manualLock: scaffold.lockManualSourceSelection) else {
            stopStartupDeadline()
            let skip = scaffold.autoSwitchMediaOnPlayerError ? "manual_selection_locked" : "auto_switch_disabled"
            playbackLog.info("跳过自动换源 req=#\(requestID) source=\(failedMedia?.mediaSourceId ?? "-") reason=\(skip)")
            return
        }

        switchWait = .grace
        resumeAutomaticSelection()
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

    @ViewBuilder
    private func sourceDownloadControl(_ item: AniMediaItem, standalone: Bool = false, compact: Bool = true) -> some View {
        if landscapePage == .source {
            if case .localFile = item.download {
                EmptyView()
            } else {
                Button {
                    landscapeDownload = (item, standalone)
                    landscapePage = .sourceDownload
                } label: {
                    downloadControlLabel(AniL10n.string(forKey: "episode_download_title"), mediaID: item.mediaId, compact: true)
                }
                .buttonStyle(.borderless)
                .disabled(pendingDownloadMediaID != nil)
            }
        } else {
            portraitDownloadControl(item, standalone: standalone, compact: compact)
        }
    }

    @ViewBuilder
    private func portraitDownloadControl(_ item: AniMediaItem, standalone: Bool, compact: Bool) -> some View {
        switch item.download {
        case .httpStreaming, .webVideo:
            Button {
                enqueueOnlineDownload(onlineDownloadRequest(item, standalone: standalone))
            } label: {
                downloadControlLabel(
                    AniL10n.string(forKey: "episode_download_online", fallback: "Download for offline playback"),
                    mediaID: item.mediaId, compact: compact
                )
            }
            .buttonStyle(.borderless)
            .disabled(pendingDownloadMediaID != nil)

        case .magnetLink, .httpTorrentFile:
            Menu {
                Button {
                    submitTorrentDownload(item, remote: false)
                } label: {
                    Label(AniL10n.string(forKey: "episode_download_device", fallback: "Download on device"), systemImage: "arrow.down.to.line")
                }
                Button {
                    submitTorrentDownload(item, remote: true)
                } label: {
                    Label(AniL10n.string(forKey: "episode_download_qbt", fallback: "Send to qBittorrent"), systemImage: "server.rack")
                }
            } label: {
                downloadControlLabel(
                    AniL10n.string(forKey: "episode_download_title", fallback: "Download"),
                    mediaID: item.mediaId, compact: compact
                )
            }
            .menuOrder(.fixed)
            .buttonStyle(.borderless)
            .disabled(pendingDownloadMediaID != nil)

        case .localFile:
            EmptyView()
        }
    }

    @ViewBuilder
    private func downloadControlLabel(_ title: String, mediaID: String, compact: Bool) -> some View {
        if compact {
            Group {
                if pendingDownloadMediaID == mediaID {
                    ProgressView().controlSize(.small)
                } else {
                    Image(systemName: "arrow.down.to.line")
                        .font(.system(size: 17, weight: .semibold))
                }
            }
            .frame(width: 36, height: 36)
            .background(Color.accentColor.opacity(0.12), in: RoundedRectangle(cornerRadius: 10))
            .frame(width: 44, height: 44)
            .contentShape(Rectangle())
            .tint(.accentColor)
            .accessibilityLabel(title)
            .help(title)
        } else {
            Label(title, systemImage: "arrow.down.to.line")
        }
    }

    private func submitTorrentDownload(_ item: AniMediaItem, remote: Bool) {
        guard pendingDownloadMediaID == nil else { return }
        pendingDownloadMediaID = item.mediaId
        Task {
            defer { pendingDownloadMediaID = nil }
            do {
                if remote {
                    try await container.submitTorrentToQBittorrent(item.download)
                    downloadMessage = AniL10n.string(forKey: "episode_download_qbt_sent", fallback: "Sent to qBittorrent.")
                } else {
                    guard let url = URL(string: item.download.uri) else { throw URLError(.badURL) }
                    let task = try await container.torrentDownloads.importTorrent(
                        from: url, maxConnections: container.appSettingsState.snapshot.bitTorrent.maxConnections
                    )
                    if task.nativeTransfer != nil, task.nativeTransfer?.hasSelection != true {
                        downloadMessage = AniL10n.string(
                            forKey: "episode_download_device_choose_files",
                            fallback: "Added to Downloads. Open the task there to select its files."
                        )
                    } else {
                        downloadMessage = AniL10n.string(forKey: "episode_download_added", fallback: "Added to Downloads.")
                    }
                }
            } catch {
                downloadMessage = error.localizedDescription
            }
        }
    }

    private func onlineDownloadRequest(_ item: AniMediaItem, standalone: Bool) -> OnlineDownloadRequest {
        let unique = UUID().uuidString
        let downloadID: String
        if !standalone, effectiveSubjectID > 0, let episodeSort = currentEpisode?.sort {
            downloadID = "sub\(effectiveSubjectID)_ep\(episodeSort)_\(unique)"
        } else {
            downloadID = unique
        }
        return OnlineDownloadRequest(item: item, id: downloadID)
    }

    private func enqueueOnlineDownload(_ request: OnlineDownloadRequest, allowCaptcha: Bool = true) {
        guard pendingDownloadMediaID == nil else { return }
        pendingDownloadMediaID = request.item.mediaId
        let sources = activeSources
        Task {
            defer { pendingDownloadMediaID = nil }
            do {
                let stream = try await resolveOnlineStream(request.item, sources: sources)
                guard let scheme = stream.streamURL.scheme?.lowercased(), ["http", "https"].contains(scheme),
                      stream.streamURL.host != nil else { throw URLError(.unsupportedURL) }
                let item = request.item
                let title = item.properties.episodeName.isEmpty ? item.originalTitle : item.properties.episodeName
                _ = try await container.downloadManager.enqueueDownload(
                    downloadID: request.id, url: stream.streamURL, headers: stream.headers, displayTitle: title
                )
                downloadMessage = AniL10n.string(forKey: "episode_download_added", fallback: "Added to Downloads.")
            } catch WebVideoExtractionError.captchaRequired(let url) where allowCaptcha {
                activePlayerMenu = nil
                downloadCaptcha = DownloadCaptchaContext(request: request, url: url)
            } catch {
                downloadMessage = error.localizedDescription
            }
        }
    }

    private func resolveOnlineStream(_ item: AniMediaItem, sources: [any MediaSource]) async throws -> ExtractedWebVideo {
        try await OnlinePlayback.resolve(item, source: sources.first { $0.mediaSourceId == item.mediaSourceId },
                                         timings: StreamTimings(), timeout: .seconds(20))
    }

    // MARK: - Danmaku, OP/ED Skip, Screenshot, Progress

    private func startDanmakuLoad(
        overrideDandanplayEpisodeID: Int64?,
        overrideEpisodeID: Int64? = nil,
        overrideSubjectID: Int64? = nil
    ) {
        danmakuTask?.cancel()
        let epID = overrideEpisodeID ?? Int64(currentEpisodeID)
        let subjID = overrideSubjectID ?? Int64(effectiveSubjectID)
        let applyNoiseFilter = container.appSettingsState.snapshot.danmaku.useServerFilteredPool
        isLoadingDanmaku = true
        danmakuStatusText = "正在自动加载弹幕..."

        danmakuTask = Task {
            let loader = DanmakuLoader(api: container.api, cacheRepository: container.danmakuCacheRepository)
            var isFirstTimeline = true
            for await update in await loader.streamEpisodeDanmaku(
                episodeID: epID,
                subjectID: subjID,
                dandanplayEpisodeIDOverride: overrideDandanplayEpisodeID,
                applyNoiseFilter: applyNoiseFilter
            ) {
                guard !Task.isCancelled else { return }
                danmakuCount = update.items.count
                danmakuAniCount = update.aniCount
                danmakuDandanplayCount = update.dandanplayCount
                danmakuStatusText = update.statusText
                isLoadingDanmaku = !update.isFinished
                danmakuEngine.setTimeline(
                    update.items,
                    currentPlayTimeMs: playerController.currentTimeMillis,
                    preserveActive: !isFirstTimeline
                )
                isFirstTimeline = false
            }
            isLoadingDanmaku = false
        }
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
        guard episodeID != currentEpisodeID || isLocalVideoMode else { return }
        resetSearchDecision()
        fetchTask?.cancel()
        playbackSession.reset(.cancelled)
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
        statusBanner = "已跳过片头/片尾 (+\(Int(skipSeconds)) 秒)"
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
            statusBanner = "当前无法截取画面"
        }
    }
    #endif

    private func pictureInPictureErrorMessage(_ failure: PlayerPictureInPictureFailure) -> String {
        switch failure {
        case .unavailable:
            AniL10n.string(forKey: "player_pip_unavailable", fallback: "Picture in Picture could not start for this video.")
        case .renderUnavailable:
            AniL10n.string(forKey: "player_pip_render_unavailable", fallback: "MPV could not prepare a video frame for Picture in Picture.")
        case .system(let description):
            description
        }
    }

    private func handleScenePhaseChange(_ phase: ScenePhase) {
        guard phase == .background, playerController.isPlaying,
              !playerController.isContinuingInPictureInPicture else { return }
        switch container.appSettingsState.snapshot.videoScaffold.backgroundBehavior {
        case .pause:
            playerController.pause()
        case .autoPictureInPicture:
            if playerController.isPictureInPictureSupported {
                playerController.startPictureInPicture()
            }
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

    private func applySubtitlePreferences() {
        let settings = container.appSettingsState.snapshot.videoScaffold
        playerController.configureSubtitles(
            scalePercent: settings.subtitleScalePercent,
            delayMillis: settings.subtitleDelayMillis
        )
    }

    private func applyTimedOpeningOrEndingSkip(seconds: Double, settings: VideoScaffoldSettings) -> Bool {
        let intro = Double(settings.introSkipSeconds)
        let outro = Double(settings.outroSkipSeconds)
        let duration = playerController.durationSeconds
        let room = container.watchTogetherManager
        guard settings.autoSkipOpEd, playerController.isPlaying, !isScrubbingProgress,
              !(room.isInRoom && !room.isHost && room.isFollowing),
              intro + outro + 2 < duration else { return false }
        let destination: Double
        if !didSkipTimedIntro, seconds < intro {
            didSkipTimedIntro = true
            destination = intro
        } else if !didSkipTimedOutro, outro > 0, seconds >= duration - outro, seconds < duration - 0.15 {
            didSkipTimedOutro = true
            destination = duration - 0.15
        } else {
            return false
        }
        playerController.seek(toSeconds: destination)
        danmakuEngine.clearActive()
        reportWatchTogetherIfHost()
        return true
    }

    private func installPlayerCallbacks(advanceEpisode: Bool) {
        playerController.onPlaybackReady = { token in
            guard token == activePlayerLoadToken else { return }
            playbackSession.playerPrepared(token: token)
            playbackLog.info("播放器就绪 req=#\(currentPlaybackRequestID) load=#\(token)")
        }
        playerController.onPlaybackError = nil
        playerController.onPlaybackErrorWithToken = { token, message in
            handlePlayerFailure(token: token, message: message, reason: "player_error")
        }
        playerController.onPlaybackEnded = {
            guard let token = activePlayerLoadToken, token == playerController.currentLoadToken else { return }
            if playbackPhase == .preparingPlayer {
                handlePlayerFailure(token: token, message: AniL10n.string(forKey: "player_open_ended"),
                                    reason: "ended_before_start")
                return
            }
            guard playbackPhase == .playing, advanceEpisode,
                  container.appSettingsState.snapshot.videoScaffold.autoPlayNext,
                  let episodes = subject?.episodes,
                  let index = episodes.firstIndex(where: { Int($0.episodeId) == currentEpisodeID }),
                  episodes.indices.contains(index + 1) else { return }
            switchEpisode(to: Int(episodes[index + 1].episodeId))
        }
    }

    private func observePlaybackPosition(_ seconds: Double) {
        guard let token = activePlayerLoadToken, token == playerController.currentLoadToken else { return }
        if playbackSession.recordPosition(seconds, token: token, status: playerController.status) {
            if currentSelectionMode == .manual, let selectedMedia { rememberPlayingSource(selectedMedia) }
            if let started = resolvingSince {
                notePerformance(.ready(seconds: Date().timeIntervalSince(started)), media: selectedMedia)
                playbackLog.info("起播总耗时 ms=\(Int(Date().timeIntervalSince(searchStartedAt) * 1000)) source=\(selectedMedia?.mediaSourceId ?? "-") req=#\(currentPlaybackRequestID) load=#\(token) engine=\(playerController.activeEngine.rawValue)")
            }
            resetSearchDecision()
        }
        if playbackPhase == .playing { handlePlaybackProgressTick(seconds: seconds) }
    }

    private func watchPlaybackClock(_ token: UInt64) async {
        while !Task.isCancelled, token == activePlayerLoadToken {
            do { try await Task.sleep(for: .seconds(1)) } catch { return }
            guard !Task.isCancelled, token == activePlayerLoadToken,
                  token == playerController.currentLoadToken else { return }
            guard let timeout = playbackSession.timeout(token: token, status: playerController.status,
                  mayMonitor: scenePhase == .active && !isScrubbingProgress) else { continue }
            let startup = timeout == .startup
            handlePlayerFailure(token: token, message: AniL10n.string(forKey: startup ? "player_startup_timeout" : "player_stall_timeout"),
                                reason: startup ? "startup_timeout" : "stall_timeout")
            return
        }
    }

    private func handlePlayerFailure(token: UInt64, message: String, reason: String) {
        guard token == playerController.currentLoadToken, token == activePlayerLoadToken else { return }
        let issue = reason.hasSuffix("_timeout") ? PlaybackIssue.timeout : playerController.lastIssue
        let engine = playerController.activeEngine
        let preferAnotherRoute = issue == .timeout && playbackPhase == .preparingPlayer
            && allowsSourceSwitch && nextAutomaticCandidate != nil
        if engine == .mpv, let retry = playbackSession.takeRecovery(token: token, issue: issue,
                                                                   hasAlternative: preferAnotherRoute) {
            retryingWithAVPlayer = true
            let next = playerController.load(url: retry.url, headers: retry.headers, resumeAtSeconds: retry.resumeAt,
                                             engine: .avPlayer)
            playbackSession.attachPlayer(token: next)
            playbackLog.warning("同源切换播放器 req=#\(currentPlaybackRequestID) load=#\(token)->#\(next) from=mpv to=avPlayer issue=\(issue.code) trigger=\(reason)")
            return
        }
        guard playbackSession.failPlayer(token: token) else { return }
        let request = currentPlaybackRequestID
        let mode = currentSelectionMode
        let failedMedia = selectedMedia
        if let failedMedia { routeHistory.record(failedMedia) }
        playerController.stop(preservingMetadata: true)
        playbackLog.error("播放器运行出错 req=#\(request) load=#\(token) source=\(failedMedia?.mediaSourceId ?? "-") mode=\(mode.rawValue) engine=\(engine.rawValue) issue=\(issue.code) trigger=\(reason)")
        switch issue {
        case .http(429):
            applyRateLimit(MediaRateLimit())
        case .http(let status):
            statusBanner = String(format: AniL10n.string(forKey: "player_http_failure"), status)
            if [401, 403, 451].contains(status), let failedMedia {
                routeHistory.blockSource(failedMedia.mediaSourceId)
                sourceIsRestricted = status == 451
            }
        case .certificate, .trustStore, .tls: statusBanner = AniL10n.string(forKey: "player_tls_failure")
        case .unknown where message == "loading failed": statusBanner = AniL10n.string(forKey: "player_open_failure")
        default: statusBanner = message
        }
        guard !isLocalVideoMode else { return }
        handleFailureAutoSwitchIfAllowed(forRequestID: request, failedMedia: failedMedia, mode: mode, reason: reason)
    }

    private func handlePlaybackProgressTick(seconds: Double) {
        guard seconds > 0, playerController.durationSeconds > 10 else { return }

        if seconds >= playerController.durationSeconds * 0.8, preloadTask == nil { warmNextEpisodeIfNeeded() }

        // Report periodic Watch Together heartbeat when hosting
        if container.watchTogetherManager.isInRoom && container.watchTogetherManager.isHost &&
            abs(seconds - lastWatchTogetherReportSeconds) >= 5 {
            lastWatchTogetherReportSeconds = seconds
            reportWatchTogetherIfHost()
        }

        let skipSettings = container.appSettingsState.snapshot.videoScaffold
        let usesEpisodeMarkers = skipSettings.introSkipSeconds == 0 && skipSettings.outroSkipSeconds == 0
        if !usesEpisodeMarkers, applyTimedOpeningOrEndingSkip(seconds: seconds, settings: skipSettings) { return }

        let nowMs = Int64(seconds * 1000)
        if usesEpisodeMarkers, let matchingRule = autoSkipRuleTimesMs.first(where: { ruleMs in
            !triggeredSkipRulesMs.contains(ruleMs) && nowMs >= (ruleMs - 1_000) && nowMs <= (ruleMs + 5_000)
        }) {
            if container.appSettingsState.snapshot.videoScaffold.autoSkipOpEd {
                performOpEdSkip(ruleMs: matchingRule)
            } else {
                activeSkipPromptRuleMs = matchingRule
            }
        } else if let currentPrompt = activeSkipPromptRuleMs, !usesEpisodeMarkers || abs(nowMs - currentPrompt) > 10_000 {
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
            let ownerID = playbackOwnerID
            Task {
                try? await container.playbackHistoryRepository.upsertLocalProgress(
                    episodeID: epID,
                    subjectID: subjID,
                    positionMillis: posMs,
                    durationMillis: durMs,
                    episodeSort: ep.flatMap { Double($0.sort) },
                    subjectName: subj?.nameCn.isEmpty == false ? subj?.nameCn : subj?.name,
                    subjectImageURL: subj?.imageLarge,
                    episodeName: ep?.nameCn.isEmpty == false ? ep?.nameCn : ep?.name,
                    ownerID: ownerID
                )
            }
        }

        // Auto mark watched once past 90% progress.
        if container.appSettingsState.snapshot.videoScaffold.autoMarkDone,
           !hasAutoMarkedWatched && playerController.progressFraction >= 0.90,
           !playbackOwnerID.isEmpty, playbackOwnerID == container.playbackOwnerID,
           let subjID = subject?.id {
            hasAutoMarkedWatched = true
            let epID = Int64(currentEpisodeID)
            let ownerID = playbackOwnerID
            Task {
                try? await container.setEpisodeCollection(subjectID: subjID, episodeID: epID, type: .done, ownerID: ownerID)
            }
        }
    }

    private func statusLabel(for state: MediaSourceFetchState?) -> String {
        switch state {
        case .suspended(let seconds): String(format: AniL10n.string(forKey: "source_pause"), seconds)
        case .duplicate: AniL10n.string(forKey: "source_duplicate")
        case .none, .idle: "空闲"
        case .working: "搜索中..."
        case .succeeded(let count): "\(count) 条"
        case .rateLimited(let s): "请求受限 (\(s) 秒)"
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

#if canImport(UIKit)
private struct EpisodeAirPlayPicker: UIViewRepresentable {
    @Environment(\.colorScheme) private var colorScheme

    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.activeTintColor = .systemBlue
        picker.prioritizesVideoDevices = true
        return picker
    }

    func updateUIView(_ view: AVRoutePickerView, context: Context) {
        view.tintColor = colorScheme == .dark ? .white : .label
    }
}
#endif

private struct PlayerGlassGroup<Content: View>: View {
    let spacing: CGFloat
    @ViewBuilder let content: Content

    var body: some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
        #else
        content
        #endif
    }
}

struct PlayerGlassChrome<S: Shape>: ViewModifier {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast

    let shape: S
    var prominent = false
    var interactive = true

    func body(content: Content) -> some View {
        surface(content)
            .foregroundStyle(.white)
            .environment(\.colorScheme, .dark)
    }

    @ViewBuilder
    private func surface(_ content: Content) -> some View {
        if reduceTransparency || contrast == .increased {
            content
                .background(Color(white: prominent ? 0.22 : 0.12), in: shape)
                .overlay(shape.stroke(Color.white.opacity(0.28), lineWidth: 1).allowsHitTesting(false))
        } else {
            glass(content)
        }
    }

    @ViewBuilder
    private func glass(_ content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            content
                .glassEffect(
                    .regular.tint(.black.opacity(prominent ? 0.25 : 0.13)).interactive(interactive),
                    in: shape
                )
        } else {
            fallback(content)
        }
        #else
        fallback(content)
        #endif
    }

    private func fallback(_ content: Content) -> some View {
        content
            .background {
                shape.fill(.regularMaterial)
                    .overlay(shape.fill(Color.black.opacity(prominent ? 0.16 : 0.28)))
            }
            .overlay(shape.stroke(Color.white.opacity(0.17), lineWidth: 0.5).allowsHitTesting(false))
    }
}

private struct PlayerControlButtonStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .opacity(configuration.isPressed ? 0.87 : 1)
            .animation(reduceMotion ? nil : .easeOut(duration: 0.15), value: configuration.isPressed)
    }
}

private struct IdentifiableURL: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}
