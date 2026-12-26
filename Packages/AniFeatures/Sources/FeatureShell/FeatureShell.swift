import AniAPI
import AniCore
import AniDesignSystem
import AniDomain
import FeatureComment
import FeatureDownload
import FeatureEpisode
import FeatureExploration
import FeatureNotification
import FeatureOnboarding
import FeatureSettings
import FeatureSubject
import FeatureWatchTogether
import SwiftUI

/// Top-level navigation tabs: left 4 core tabs (`探索`, `追番`, `下载`, `设置`) + right detached search (`搜索`).
public enum MainTab: String, CaseIterable, Hashable, Identifiable, Sendable {
    case exploration
    case collection
    case downloads
    case settings
    case search

    public var id: String { rawValue }

    public static var primaryTabs: [MainTab] { [.exploration, .collection, .downloads, .settings] }

    public var systemImage: String {
        switch self {
        case .exploration: "safari"
        case .collection: "star"
        case .downloads: "arrow.down.circle"
        case .settings: "gearshape"
        case .search: "magnifyingglass"
        }
    }

    public var selectedSystemImage: String {
        switch self {
        case .exploration: "safari.fill"
        case .collection: "star.fill"
        case .downloads: "arrow.down.circle.fill"
        case .settings: "gearshape.fill"
        case .search: "magnifyingglass"
        }
    }

    public var title: String {
        switch self {
        case .exploration: AniL10n.string(forKey: "main_screen_page_exploration", fallback: "Explore")
        case .collection: AniL10n.string(forKey: "main_screen_page_collection", fallback: "Collections")
        case .downloads: AniL10n.string(forKey: "main_screen_page_cache_management", fallback: "Downloads")
        case .settings: AniL10n.string(forKey: "settings", fallback: "Settings")
        case .search: AniL10n.string(forKey: "exploration_search", fallback: "Search")
        }
    }
}

/// Complete typed navigation routes mirroring all 25 Animeko destinations.
public enum AppRoute: Hashable, Sendable {
    case emailLoginStart
    case emailLoginVerify(email: String, otpID: String)
    case oauthAuthorize(provider: String, isBind: Bool)
    case qrLoginDisplay
    case qrLoginScan
    case qrLoginConfirm(requestId: String)

    case subjectSearch(keyword: String?, tags: [String])
    case schedule
    case trendingRanking

    case subjectDetail(subjectId: Int)
    case subjectRelationGraph(subjectId: Int)
    case personDetail(personId: Int, role: PersonDetailRole)
    case characterDetail(characterId: Int)

    case episodeDetail(subjectId: Int, episodeId: Int)
    case localVideo(url: URL, title: String)

    case caches
    case subjectCaches(subjectId: Int)
    case cacheDetail(cacheId: String)

    case playbackHistory
    case playbackHistorySyncStatus
    case bangumiMerge

    case notifications
    case notificationDetail(notificationId: String)
    case announcements
    case announcementDetail(announcementId: String)
    case notificationSettings
    case commentThread(target: CommentThreadTarget, commentId: String, focusReplyId: String?)

    case settings(tab: SettingsTab?)
    case editMediaSource(factoryId: String, mediaSourceInstanceId: String)
    case torrentPeerSettings
}

/// Observable router handling tab selection, per-tab navigation stacks, and `ani://` deep links.
@MainActor
@Observable
public final class AppRouter {
    public var selectedTab: MainTab = .exploration
    public var pathsByTab: [MainTab: [AppRoute]] = [:]

    public init() {}

    public var path: [AppRoute] {
        get { pathsByTab[selectedTab] ?? [] }
        set { pathsByTab[selectedTab] = newValue }
    }

    public func bindingForTab(_ tab: MainTab) -> Binding<[AppRoute]> {
        Binding(
            get: { self.pathsByTab[tab] ?? [] },
            set: { self.pathsByTab[tab] = $0 }
        )
    }

    public func push(_ route: AppRoute) {
        var current = pathsByTab[selectedTab] ?? []
        current.append(route)
        pathsByTab[selectedTab] = current
    }

    public func pop() {
        var current = pathsByTab[selectedTab] ?? []
        if !current.isEmpty {
            current.removeLast()
            pathsByTab[selectedTab] = current
        }
    }

    public func popToRoot() {
        pathsByTab[selectedTab] = []
    }

    public func handle(deepLink: AniDeepLink) {
        switch deepLink {
        case .qrLoginConfirm(let requestId):
            push(.qrLoginConfirm(requestId: requestId))
        case .subjectDetail(let subjectId):
            push(.subjectDetail(subjectId: subjectId))
        case .subjectEpisodeBySort(let subjectId, _):
            push(.subjectDetail(subjectId: subjectId))
        case .episodeDetail(let episodeId):
            push(.episodeDetail(subjectId: 0, episodeId: episodeId))
        }
    }

    public func handleAsync(deepLink: AniDeepLink, resolver: DeepLinkResolver) async {
        switch deepLink {
        case .qrLoginConfirm(let requestId):
            push(.qrLoginConfirm(requestId: requestId))
        case .subjectDetail(let subjectId):
            push(.subjectDetail(subjectId: subjectId))
        case .subjectEpisodeBySort(let subjectId, let sort):
            if let episodeID = await resolver.resolveEpisodeID(subjectID: subjectId, episodeSort: sort) {
                push(.episodeDetail(subjectId: subjectId, episodeId: episodeID))
            } else {
                push(.subjectDetail(subjectId: subjectId))
            }
        case .episodeDetail(let episodeId):
            let subjectID = await resolver.resolveSubjectID(forEpisodeID: episodeId) ?? 0
            push(.episodeDetail(subjectId: subjectID, episodeId: episodeId))
        }
    }
}

/// Adaptive root shell featuring a custom 4+1 floating glass TabBar (`探索`, `追番`, `下载`, `设置` + detached `搜索`)
/// with a bottom-expanding search overlay on compact displays and `NavigationSplitView` on wide iPad displays.
public struct RootShellView: View {
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif
    @State private var router: AppRouter
    @State private var toastCenter = ToastCenter()
    @State private var isWatchTogetherPresented = false
    @State private var isSearchOverlayExpanded = false
    @Namespace private var tabBarNamespace
    private let container: AppContainer

    public init(container: AppContainer, router: AppRouter? = nil) {
        self.container = container
        self._router = State(initialValue: router ?? AppRouter())
    }

    private var usesRegularShell: Bool {
        #if os(iOS)
        horizontalSizeClass == .regular
        #else
        true
        #endif
    }

    private var shouldShowFloatingTabBar: Bool {
        !usesRegularShell && !isSearchOverlayExpanded && (router.pathsByTab[router.selectedTab] ?? []).isEmpty
    }

    private var resolvedColorScheme: ColorScheme? {
        switch container.appSettingsState.snapshot.theme.darkMode {
        case .auto: nil
        case .light: .light
        case .dark: .dark
        }
    }

    public var body: some View {
        let theme = container.appSettingsState.snapshot.theme
        ZStack {
            if usesRegularShell {
                regularShell
            } else {
                compactShell
            }
            WatchTogetherOverlayView(manager: container.watchTogetherManager) { subjectID, episodeID in
                router.push(.episodeDetail(subjectId: subjectID, episodeId: episodeID))
            }
            ToastOverlayView(toastCenter: toastCenter)
        }
        .preferredColorScheme(resolvedColorScheme)
        .tint(Color(argb: theme.seedColorARGB))
        .environment(\.aniUseBlackBackground, theme.useBlackBackground)
        .environment(\.aniFrostedGlassEnabled, theme.enableFrostedGlassEffect)
        .aniAdaptiveBackground()
        .sheet(isPresented: $isWatchTogetherPresented) {
            WatchTogetherRoomSheetView(
                manager: container.watchTogetherManager,
                onSyncToEpisode: { subjectID, episodeID in
                    isWatchTogetherPresented = false
                    router.push(.episodeDetail(subjectId: subjectID, episodeId: episodeID))
                },
                onClose: { isWatchTogetherPresented = false }
            )
        }
        .alert(
            AniL10n.string(forKey: "bangumi_session_expired_title", fallback: "Bangumi Session Expired"),
            isPresented: Binding(
                get: { container.sessionManager.isBangumiSessionExpiredPromptVisible },
                set: { if !$0 { container.sessionManager.dismissBangumiExpiredPrompt() } }
            )
        ) {
            Button(AniL10n.string(forKey: "bangumi_session_expired_login", fallback: "Re-authorize Bangumi")) {
                container.sessionManager.dismissBangumiExpiredPrompt()
                router.push(.oauthAuthorize(provider: "bangumi", isBind: true))
            }
            Button(AniL10n.string(forKey: "settings_account_popup_cancel", fallback: "Later"), role: .cancel) {
                container.sessionManager.dismissBangumiExpiredPrompt()
            }
        } message: {
            Text("请重新授权 Bangumi。")
        }
        .onOpenURL { url in
            if let deepLink = AniDeepLink(url: url) {
                Task {
                    await router.handleAsync(deepLink: deepLink, resolver: container.deepLinkResolver)
                }
            }
        }
        .task {
            await container.migrateAndHydrateServiceCredentials()
            await container.appSettingsState.load()
            await container.httpClient.updateProxy(container.appSettingsState.snapshot.proxy)
            AniL10n.setLanguageOverride(container.appSettingsState.snapshot.ui.appLanguageTag)
            container.backgroundKeepAliveManager.allowSilentAudioKeepAlive =
                container.appSettingsState.snapshot.bitTorrent.enableBackgroundAudioKeepAlive
            if let preferredTab = MainTab(rawValue: container.appSettingsState.snapshot.ui.initialTab) {
                router.selectedTab = preferredTab
            }
            Task {
                await container.mediaSourceManager.syncAllSubscriptions(force: false)
            }
            await container.sessionManager.restoreSession()
            if container.sessionManager.isSignedIn {
                await container.notificationBadgeManager.refresh()
                Task {
                    await container.flushPendingOfflineSync()
                    _ = await container.syncPeerFilterRules()
                }
            }
        }
    }

    private var compactShell: some View {
        ZStack(alignment: .bottom) {
            Group {
                switch router.selectedTab {
                case .exploration, .search:
                    tabStack(for: .exploration)
                case .collection:
                    tabStack(for: .collection)
                case .downloads:
                    tabStack(for: .downloads)
                case .settings:
                    tabStack(for: .settings)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)

            if shouldShowFloatingTabBar {
                floatingBottomBar
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }

            if isSearchOverlayExpanded {
                BottomExpandingSearchOverlay(
                    container: container,
                    onDismiss: {
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                            isSearchOverlayExpanded = false
                        }
                    },
                    onSelectSubject: { subjectID in
                        withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                            isSearchOverlayExpanded = false
                        }
                        router.push(.subjectDetail(subjectId: subjectID))
                    }
                )
                .transition(.move(edge: .bottom).combined(with: .opacity))
                .zIndex(1)
            }
        }
        .animation(.spring(response: 0.3, dampingFraction: 0.86), value: shouldShowFloatingTabBar)
    }

    private var floatingBottomBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 4) {
                ForEach(MainTab.primaryTabs) { tab in
                    let isSelected = router.selectedTab == tab || (router.selectedTab == .search && tab == .exploration)
                    Button {
                        withAnimation(.spring(response: 0.3, dampingFraction: 0.8)) {
                            if router.selectedTab == tab {
                                router.popToRoot()
                            } else {
                                router.selectedTab = tab
                            }
                        }
                    } label: {
                        VStack(spacing: 2) {
                            Image(systemName: isSelected ? tab.selectedSystemImage : tab.systemImage)
                                .font(.system(size: 18, weight: .medium))
                            Text(tab.title)
                                .font(.system(size: 10, weight: isSelected ? .semibold : .medium))
                                .lineLimit(1)
                        }
                        .foregroundStyle(isSelected ? Color.accentColor : Color.secondary)
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                        .background {
                            if isSelected {
                                Capsule()
                                    .fill(Color.accentColor.opacity(0.14))
                                    .matchedGeometryEffect(id: "floatingTabHighlight", in: tabBarNamespace)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(4)
            .frame(height: 58)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(.primary.opacity(0.08), lineWidth: 0.5)
            )
            .shadow(color: .black.opacity(0.12), radius: 12, y: 6)

            Button {
                withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                    isSearchOverlayExpanded = true
                }
            } label: {
                Image(systemName: MainTab.search.systemImage)
                    .font(.system(size: 20, weight: .medium))
                    .foregroundStyle(.primary)
                    .frame(width: 58, height: 58)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(
                        Circle()
                            .strokeBorder(.primary.opacity(0.08), lineWidth: 0.5)
                    )
                    .shadow(color: .black.opacity(0.12), radius: 12, y: 6)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(MainTab.search.title)
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 8)
    }

    private func tabStack(for tab: MainTab) -> some View {
        NavigationStack(path: router.bindingForTab(tab)) {
            tabRootView(for: tab)
                .navigationDestination(for: AppRoute.self, destination: destinationView(for:))
        }
    }

    private var regularShell: some View {
        NavigationSplitView {
            List(selection: Binding<MainTab?>(
                get: { router.selectedTab },
                set: { if let tab = $0 { router.selectedTab = tab } }
            )) {
                ForEach(MainTab.allCases) { tab in
                    Label(tab.title, systemImage: tab.systemImage)
                        .tag(tab)
                }
            }
            .navigationTitle("Animeko")
            .toolbar {
                ToolbarItemGroup {
                    Button {
                        router.push(.schedule)
                    } label: {
                        Image(systemName: "calendar")
                    }
                    Button {
                        router.push(.settings(tab: .profile))
                    } label: {
                        Image(systemName: container.sessionManager.isSignedIn ? "person.crop.circle.fill" : "person.crop.circle")
                    }
                }
            }
        } detail: {
            tabStack(for: router.selectedTab)
        }
    }

    private var explorationTab: some View {
        ExplorationRootView(
            container: container,
            onOpenSubject: { router.push(.subjectDetail(subjectId: $0)) },
            onOpenSearch: {
                if usesRegularShell {
                    router.selectedTab = .search
                } else {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) {
                        isSearchOverlayExpanded = true
                    }
                }
            },
            onOpenSchedule: { router.push(.schedule) },
            onOpenTrending: { router.push(.trendingRanking) },
            onOpenNotifications: { router.push(.notifications) },
            onOpenAccountSettings: { router.push(.settings(tab: .profile)) }
        )
    }

    private var collectionsTab: some View {
        CollectionsRootView(
            container: container,
            onOpenSubject: { router.push(.subjectDetail(subjectId: $0)) },
            onOpenEpisode: { router.push(.episodeDetail(subjectId: $0, episodeId: $1)) },
            onOpenLogin: { router.push(.emailLoginStart) },
            onOpenSchedule: { router.push(.schedule) },
            onOpenNotifications: { router.push(.notifications) },
            onOpenAccountSettings: { router.push(.settings(tab: .profile)) }
        )
    }

    private var downloadsTab: some View {
        DownloadsRootView(
            container: container,
            onOpenCacheDetail: { router.push(.cacheDetail(cacheId: $0)) },
            onOpenSchedule: { router.push(.schedule) },
            onOpenNotifications: { router.push(.notifications) },
            onOpenAccountSettings: { router.push(.settings(tab: .profile)) },
            onPlayLocalVideo: { url, title in
                router.push(.localVideo(url: url, title: title))
            }
        )
    }

    private var settingsTab: some View {
        SettingsRootView(
            initialTab: nil,
            container: container,
            onOpenLogin: { router.push(.emailLoginStart) },
            onOpenQRScan: { router.push(.qrLoginScan) },
            onOpenBangumiMerge: { router.push(.bangumiMerge) },
            onOpenPlaybackHistory: { router.push(.playbackHistory) },
            onOpenWatchTogether: { isWatchTogetherPresented = true },
            onOpenEditSource: { factoryID, instanceID in
                router.push(.editMediaSource(factoryId: factoryID, mediaSourceInstanceId: instanceID))
            }
        )
    }

    private var searchTab: some View {
        SubjectSearchView(
            container: container,
            initialKeyword: nil,
            initialTags: [],
            onOpenSubject: { router.push(.subjectDetail(subjectId: $0)) }
        )
    }

    @ViewBuilder
    private func tabRootView(for tab: MainTab) -> some View {
        switch tab {
        case .exploration: explorationTab
        case .collection: collectionsTab
        case .downloads: downloadsTab
        case .settings: settingsTab
        case .search: searchTab
        }
    }

    @ViewBuilder
    private func destinationView(for route: AppRoute) -> some View {
        switch route {
        case .emailLoginStart:
            EmailLoginStartView(
                sessionManager: container.sessionManager,
                onNavigateToVerify: { email, otpID in
                    router.push(.emailLoginVerify(email: email, otpID: otpID))
                },
                onStartOAuth: { provider in
                    router.push(.oauthAuthorize(provider: provider, isBind: false))
                },
                onStartQRLoginDisplay: {
                    router.push(.qrLoginDisplay)
                }
            )
        case .emailLoginVerify(let email, let otpID):
            EmailLoginVerifyView(
                email: email,
                otpID: otpID,
                sessionManager: container.sessionManager,
                onAuthenticated: {
                    router.popToRoot()
                    toastCenter.show("Signed in", systemImage: "checkmark.circle.fill")
                }
            )
        case .oauthAuthorize(let provider, let isBind):
            OAuthAuthorizeView(
                provider: provider,
                isBind: isBind,
                sessionManager: container.sessionManager,
                onAuthenticated: {
                    router.popToRoot()
                    toastCenter.show("Authorization complete", systemImage: "checkmark.circle.fill")
                }
            )
        case .qrLoginDisplay:
            QRLoginDisplayView(
                sessionManager: container.sessionManager,
                onAuthenticated: {
                    router.popToRoot()
                    toastCenter.show("登录成功", systemImage: "checkmark.circle.fill")
                }
            )
        case .qrLoginScan:
            QRLoginScanView { requestID in
                router.push(.qrLoginConfirm(requestId: requestID))
            }
        case .qrLoginConfirm(let requestId):
            QRLoginConfirmView(
                requestID: requestId,
                sessionManager: container.sessionManager,
                onFinished: {
                    router.popToRoot()
                    toastCenter.show("Device login updated")
                }
            )
        case .subjectSearch(let keyword, let tags):
            SubjectSearchView(
                container: container,
                initialKeyword: keyword,
                initialTags: tags,
                onOpenSubject: { router.push(.subjectDetail(subjectId: $0)) }
            )
        case .schedule:
            ScheduleView(
                container: container,
                onOpenSubject: { router.push(.subjectDetail(subjectId: $0)) },
                onOpenEpisode: { router.push(.episodeDetail(subjectId: $0, episodeId: $1)) }
            )
        case .trendingRanking:
            TrendingRankingView(
                container: container,
                onOpenSubject: { router.push(.subjectDetail(subjectId: $0)) }
            )
        case .subjectDetail(let subjectId):
            SubjectDetailsView(
                subjectID: subjectId,
                container: container,
                onOpenEpisode: { router.push(.episodeDetail(subjectId: $0, episodeId: $1)) },
                onOpenSubject: { router.push(.subjectDetail(subjectId: $0)) },
                onOpenPerson: { router.push(.personDetail(personId: $0, role: .person)) },
                onOpenCharacter: { router.push(.characterDetail(characterId: $0)) },
                onOpenRelationGraph: { router.push(.subjectRelationGraph(subjectId: $0)) },
                onSearchTag: { router.push(.subjectSearch(keyword: nil, tags: [$0])) }
            )
        case .subjectRelationGraph(let subjectId):
            SubjectRelationGraphView(
                subjectID: subjectId,
                container: container,
                onOpenSubject: { router.push(.subjectDetail(subjectId: $0)) }
            )
        case .personDetail(let personId, _):
            PersonDetailsView(
                personID: personId,
                container: container,
                onOpenSubject: { router.push(.subjectDetail(subjectId: $0)) }
            )
        case .characterDetail(let characterId):
            CharacterDetailsView(
                characterID: characterId,
                container: container,
                onOpenSubject: { router.push(.subjectDetail(subjectId: $0)) }
            )
        case .episodeDetail(let subjectId, let episodeId):
            EpisodePlaybackView(
                subjectID: subjectId,
                episodeID: episodeId,
                container: container,
                onOpenSubject: { router.push(.subjectDetail(subjectId: $0)) },
                onOpenCommentThread: { commentID in
                    router.push(.commentThread(
                        target: .episode(subjectId: subjectId, episodeId: episodeId),
                        commentId: commentID,
                        focusReplyId: nil
                    ))
                }
            )
        case .localVideo(let url, let title):
            EpisodePlaybackView(
                localVideoURL: url,
                localVideoTitle: title,
                container: container
            )
        case .caches:
            DownloadsRootView(
                container: container,
                onOpenCacheDetail: { router.push(.cacheDetail(cacheId: $0)) },
                onPlayLocalVideo: { url, title in
                    router.push(.localVideo(url: url, title: title))
                }
            )
        case .subjectCaches(let subjectId):
            DownloadsRootView(
                container: container,
                subjectIDFilter: subjectId,
                onOpenCacheDetail: { router.push(.cacheDetail(cacheId: $0)) },
                onPlayLocalVideo: { url, title in
                    router.push(.localVideo(url: url, title: title))
                }
            )
        case .cacheDetail(let cacheId):
            CacheDetailView(cacheID: cacheId, container: container)
        case .playbackHistory:
            PlaybackHistoryView(
                container: container,
                onOpenEpisode: { router.push(.episodeDetail(subjectId: $0, episodeId: $1)) },
                onOpenSyncStatus: { router.push(.playbackHistorySyncStatus) }
            )
        case .playbackHistorySyncStatus:
            PlaybackHistorySyncStatusView(container: container)
        case .bangumiMerge:
            BangumiMergeView(container: container)
        case .notifications, .notificationDetail:
            NotificationCenterView(
                container: container,
                onOpenAnnouncements: { router.push(.announcements) },
                onOpenSettings: { router.push(.notificationSettings) },
                onOpenTarget: { target in
                    if let commentID = target.commentId, let epID = target.episodeId {
                        router.push(.commentThread(
                            target: .episode(subjectId: Int(target.subjectId ?? 0), episodeId: Int(epID)),
                            commentId: commentID,
                            focusReplyId: target.replyId
                        ))
                    } else if let epID = target.episodeId {
                        router.push(.episodeDetail(subjectId: Int(target.subjectId ?? 0), episodeId: Int(epID)))
                    } else if let subjID = target.subjectId {
                        router.push(.subjectDetail(subjectId: Int(subjID)))
                    } else if let personID = target.personId {
                        router.push(.personDetail(personId: Int(personID), role: .person))
                    } else if let charID = target.characterId {
                        router.push(.characterDetail(characterId: Int(charID)))
                    }
                }
            )
        case .announcements, .announcementDetail:
            AnnouncementsView(container: container)
        case .notificationSettings:
            NotificationSettingsView(container: container)
        case .commentThread(let target, let commentId, let focusReplyId):
            CommentThreadView(
                target: target,
                commentID: commentId,
                focusReplyID: focusReplyId,
                container: container
            )
        case .settings(let tab):
            SettingsRootView(
                initialTab: tab,
                container: container,
                onOpenLogin: { router.push(.emailLoginStart) },
                onOpenQRScan: { router.push(.qrLoginScan) },
                onOpenBangumiMerge: { router.push(.bangumiMerge) },
                onOpenPlaybackHistory: { router.push(.playbackHistory) },
                onOpenWatchTogether: { isWatchTogetherPresented = true },
                onOpenEditSource: { factoryID, instanceID in
                    router.push(.editMediaSource(factoryId: factoryID, mediaSourceInstanceId: instanceID))
                }
            )
        case .editMediaSource(let factoryId, let mediaSourceInstanceId):
            MediaSourceEditorView(factoryID: factoryId, instanceID: mediaSourceInstanceId, container: container)
        case .torrentPeerSettings:
            SettingsRootView(initialTab: .bitTorrent, container: container)
        }
    }
}

private struct BottomExpandingSearchOverlay: View {
    let container: AppContainer
    let onDismiss: () -> Void
    let onSelectSubject: (Int) -> Void

    @State private var keyword = ""
    @State private var sortBy: AniSubjectSearchSortBy = .relevance
    @State private var results: [AniSubjectSearch] = []
    @State private var recentQueries: [String] = []
    @State private var isSearching = false
    @State private var hasSearched = false
    @State private var errorMessage: String?
    @FocusState private var isSearchFieldFocused: Bool

    private var trimmedKeyword: String {
        keyword.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    var body: some View {
        VStack(spacing: 0) {
            topBar
            Divider()
            contentList
            bottomInputBar
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(.background)
        .aniAdaptiveBackground()
        .task {
            await loadHistory()
            try? await Task.sleep(for: .milliseconds(120))
            isSearchFieldFocused = true
        }
        .task(id: keyword) {
            let query = trimmedKeyword
            guard !query.isEmpty else {
                results = []
                errorMessage = nil
                hasSearched = false
                isSearching = false
                return
            }
            try? await Task.sleep(for: .milliseconds(350))
            guard !Task.isCancelled else { return }
            await performSearch(recordHistory: false)
        }
    }

    private var topBar: some View {
        HStack {
            Text("搜索")
                .font(.title2.bold())
            Spacer()
            Menu {
                ForEach(AniSubjectSearchSortBy.allCases, id: \.self) { option in
                    Button {
                        sortBy = option
                        if !trimmedKeyword.isEmpty {
                            Task { await performSearch(recordHistory: false) }
                        }
                    } label: {
                        if sortBy == option {
                            Label(sortLabel(for: option), systemImage: "checkmark")
                        } else {
                            Text(sortLabel(for: option))
                        }
                    }
                }
            } label: {
                HStack(spacing: 4) {
                    Image(systemName: "arrow.up.arrow.down")
                    Text(sortLabel(for: sortBy))
                        .font(.subheadline)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule())
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    private var contentList: some View {
        List {
            if trimmedKeyword.isEmpty {
                if !recentQueries.isEmpty {
                    Section {
                        ForEach(recentQueries, id: \.self) { query in
                            Button {
                                keyword = query
                                Task { await performSearch(recordHistory: true) }
                            } label: {
                                Label(query, systemImage: "clock")
                                    .foregroundStyle(.primary)
                            }
                            .swipeActions(edge: .trailing) {
                                Button(role: .destructive) {
                                    Task {
                                        try? await container.searchHistoryRepository.deleteQuery(query)
                                        await loadHistory()
                                    }
                                } label: {
                                    Label("删除", systemImage: "trash")
                                }
                            }
                        }
                    } header: {
                        HStack {
                            Text("最近搜索")
                            Spacer()
                            Button("清除") {
                                Task {
                                    try? await container.searchHistoryRepository.clearAll()
                                    await loadHistory()
                                }
                            }
                            .font(.caption)
                        }
                    }
                }
            } else if isSearching && results.isEmpty {
                HStack {
                    Spacer()
                    ProgressView()
                    Spacer()
                }
                .listRowBackground(Color.clear)
            } else if let errorMessage, results.isEmpty {
                LoadErrorCardView(message: errorMessage) {
                    Task { await performSearch(recordHistory: false) }
                }
                .listRowBackground(Color.clear)
            } else if hasSearched && results.isEmpty {
                ContentUnavailableView.search(text: trimmedKeyword)
                    .listRowBackground(Color.clear)
            } else {
                ForEach(results, id: \.id) { subject in
                    Button {
                        let query = trimmedKeyword
                        if !query.isEmpty {
                            Task {
                                try? await container.searchHistoryRepository.recordQuery(query)
                            }
                        }
                        isSearchFieldFocused = false
                        onSelectSubject(Int(subject.id))
                    } label: {
                        searchResultRow(subject)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .listStyle(.plain)
        .scrollDismissesKeyboard(.interactively)
    }

    private func searchResultRow(_ subject: AniSubjectSearch) -> some View {
        HStack(alignment: .top, spacing: 12) {
            AniAsyncImage(urlString: subject.imageLarge, blurNSFW: subject.nsfw)
                .frame(width: 60, height: 86)
                .clipShape(RoundedRectangle(cornerRadius: 8))
            VStack(alignment: .leading, spacing: 4) {
                Text(subject.nameCn.isEmpty ? subject.name : subject.nameCn)
                    .font(.headline)
                    .lineLimit(2)
                if !subject.name.isEmpty && subject.name != subject.nameCn {
                    Text(subject.name)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                HStack(spacing: 8) {
                    if let score = subject.score, !score.isEmpty {
                        Label(score, systemImage: "star.fill")
                            .font(.caption)
                            .foregroundStyle(.orange)
                    }
                    if let rank = subject.rank, rank > 0 {
                        Text("#\(rank)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    if !subject.airDate.isEmpty {
                        Text(subject.airDate)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }

    private var bottomInputBar: some View {
        HStack(spacing: 12) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                TextField("搜索番剧或标签", text: $keyword)
                    .focused($isSearchFieldFocused)
                    .submitLabel(.search)
                    .onSubmit {
                        Task { await performSearch(recordHistory: true) }
                    }
                if !keyword.isEmpty {
                    Button {
                        keyword = ""
                        results = []
                        errorMessage = nil
                        hasSearched = false
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 50)
            .background(.ultraThinMaterial, in: Capsule())
            .overlay(
                Capsule()
                    .strokeBorder(.primary.opacity(0.08), lineWidth: 0.5)
            )

            Button {
                isSearchFieldFocused = false
                onDismiss()
            } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 50, height: 50)
                    .background(.ultraThinMaterial, in: Circle())
                    .overlay(
                        Circle()
                            .strokeBorder(.primary.opacity(0.08), lineWidth: 0.5)
                    )
            }
            .buttonStyle(.plain)
            .accessibilityLabel("关闭搜索")
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .background(.bar)
    }

    private func sortLabel(for option: AniSubjectSearchSortBy) -> String {
        switch option {
        case .relevance: "相关度"
        case .airdateasc: "开播时间升序"
        case .airdatedesc: "开播时间降序"
        case .ratingasc: "评分升序"
        case .ratingdesc: "评分降序"
        case .rankasc: "排名升序"
        case .rankdesc: "排名降序"
        case .collectiondesc: "收藏数降序"
        }
    }

    private func loadHistory() async {
        recentQueries = (try? await container.searchHistoryRepository.recentQueries().map(\.content)) ?? []
    }

    private func performSearch(recordHistory: Bool) async {
        let query = trimmedKeyword
        guard !query.isEmpty else { return }
        isSearching = true
        errorMessage = nil
        defer {
            isSearching = false
            hasSearched = true
        }
        if recordHistory {
            try? await container.searchHistoryRepository.recordQuery(query)
            await loadHistory()
        }
        do {
            let response = try await container.api.subjects.searchSubjects(
                q: query,
                offset: 0,
                limit: 30,
                tags: nil,
                sortBy: sortBy
            )
            results = response.items
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
