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

    public var systemImage: String {
        switch self {
        case .exploration: "safari"
        case .collection: "star"
        case .downloads: "arrow.down.circle"
        case .settings: "gearshape"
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

/// Adaptive root shell featuring iOS 18+/26 4+1 Liquid Glass TabBar (`探索`, `追番`, `下载`, `设置` + detached `搜索`)
/// on compact displays and `NavigationSplitView` on wide iPad displays.
public struct RootShellView: View {
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif
    @State private var router: AppRouter
    @State private var toastCenter = ToastCenter()
    @State private var isWatchTogetherPresented = false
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
            Text("Your Bangumi authorization has expired. Re-authorize to continue syncing collections.")
        }
        .onOpenURL { url in
            if let deepLink = AniDeepLink(url: url) {
                Task {
                    await router.handleAsync(deepLink: deepLink, resolver: container.deepLinkResolver)
                }
            }
        }
        .task {
            await container.appSettingsState.load()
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
            }
        }
    }

    @ViewBuilder
    private var compactShell: some View {
        if #available(iOS 18.0, macOS 15.0, *) {
            TabView(selection: $router.selectedTab) {
                Tab(MainTab.exploration.title, systemImage: MainTab.exploration.systemImage, value: MainTab.exploration) {
                    tabStack(for: .exploration)
                }
                Tab(MainTab.collection.title, systemImage: MainTab.collection.systemImage, value: MainTab.collection) {
                    tabStack(for: .collection)
                }
                Tab(MainTab.downloads.title, systemImage: MainTab.downloads.systemImage, value: MainTab.downloads) {
                    tabStack(for: .downloads)
                }
                Tab(MainTab.settings.title, systemImage: MainTab.settings.systemImage, value: MainTab.settings) {
                    tabStack(for: .settings)
                }
                Tab(value: MainTab.search, role: .search) {
                    tabStack(for: .search)
                }
            }
        } else {
            TabView(selection: $router.selectedTab) {
                ForEach(MainTab.allCases) { tab in
                    tabStack(for: tab)
                        .tabItem { Label(tab.title, systemImage: tab.systemImage) }
                        .tag(tab)
                }
            }
        }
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
            onOpenSearch: { router.selectedTab = .search },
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
            onOpenAccountSettings: { router.push(.settings(tab: .profile)) }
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
        case .caches, .subjectCaches:
            DownloadsRootView(
                container: container,
                onOpenCacheDetail: { router.push(.cacheDetail(cacheId: $0)) }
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
                onOpenSettings: { router.push(.notificationSettings) }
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
