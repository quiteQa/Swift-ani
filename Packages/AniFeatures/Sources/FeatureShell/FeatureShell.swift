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
#if canImport(Network)
import Network
#endif
#if canImport(UIKit)
import UIKit
#endif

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
        case .exploration: AniL10n.string(forKey: "main_screen_page_exploration", fallback: "探索")
        case .collection: AniL10n.string(forKey: "main_screen_page_collection", fallback: "追番")
        case .downloads: AniL10n.string(forKey: "main_screen_page_cache_management", fallback: "下载")
        case .settings: AniL10n.string(forKey: "settings", fallback: "设置")
        case .search: AniL10n.string(forKey: "exploration_search", fallback: "搜索")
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

/// Adaptive root shell using native Apple `TabView` (`Tab(..., role: .search)` with Liquid Glass
/// bottom-expanding search activation on iOS 26+) on compact displays and `NavigationSplitView` on wide iPad displays.
public struct RootShellView: View {
    @Environment(\.scenePhase) private var scenePhase
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif
    @State private var router: AppRouter
    @State private var toastCenter = ToastCenter()
    @State private var isWatchTogetherPresented = false
    @State private var searchTabKeyword = ""
    @State private var downloadsSearchKeyword = ""
    @State private var incomingTorrentURL: URL?
    @State private var openedTorrentLink = false
    @State private var settingsSearchKeyword = ""
    private let container: AppContainer

    public init(container: AppContainer, router: AppRouter? = nil) {
        self.container = container
        self._router = State(initialValue: router ?? AppRouter())
    }

    private var usesRegularShell: Bool {
        #if canImport(UIKit)
        UIDevice.current.userInterfaceIdiom == .pad && horizontalSizeClass == .regular
        #elseif os(iOS)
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
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .alert(
            AniL10n.string(forKey: "bangumi_session_expired_title", fallback: "Bangumi 登录已过期"),
            isPresented: Binding(
                get: { container.sessionManager.isBangumiSessionExpiredPromptVisible },
                set: { if !$0 { container.sessionManager.dismissBangumiExpiredPrompt() } }
            )
        ) {
            Button(AniL10n.string(forKey: "bangumi_session_expired_login", fallback: "重新授权 Bangumi")) {
                container.sessionManager.dismissBangumiExpiredPrompt()
                router.push(.oauthAuthorize(provider: "bangumi", isBind: true))
            }
            Button(AniL10n.string(forKey: "settings_account_popup_cancel", fallback: "稍后"), role: .cancel) {
                container.sessionManager.dismissBangumiExpiredPrompt()
            }
        } message: {
            Text("请重新授权 Bangumi。")
        }
        .onOpenURL { url in
            if url.scheme?.lowercased() == "magnet"
                || (url.isFileURL && url.pathExtension.lowercased() == "torrent") {
                openedTorrentLink = true
                incomingTorrentURL = url
                router.selectedTab = .downloads
                router.popToRoot()
            } else if let deepLink = AniDeepLink(url: url) {
                Task {
                    await router.handleAsync(deepLink: deepLink, resolver: container.deepLinkResolver)
                }
            }
        }
        .onChange(of: scenePhase, initial: true) { _, phase in
            guard phase == .active || phase == .background else { return }
            Task { await container.torrentDownloads.setForeground(phase == .active) }
        }
        .task { await monitorSourceNetwork() }
        .task(id: shouldCheckSources) { await checkSourcesWhileActive() }
        .task(id: scenePhase) {
            guard scenePhase == .active else { return }
            while !Task.isCancelled {
                await container.torrentRSS.refreshAutomatic(
                    maxConnections: container.appSettingsState.snapshot.bitTorrent.maxConnections
                )
                do { try await Task.sleep(for: .seconds(900)) }
                catch { return }
            }
        }
        .task(id: container.sessionManager.currentUser?.id) {
            guard container.sessionManager.isSignedIn else { return }
            await container.flushPendingOfflineSync()
        }
        .task {
            await container.migrateAndHydrateServiceCredentials()
            await container.appSettingsState.load()
            await container.logWriter.setMinimumLevel(container.appSettingsState.snapshot.logLevel)
            let bootLog = AniLogger(category: "App", fileWriter: container.logWriter)
            bootLog.info("Animeko 启动完成，日志等级：\(container.appSettingsState.snapshot.logLevel.label)")
            let mcpCfg = container.appSettingsState.snapshot.mcpServer
            if mcpCfg.enabled {
                Task {
                    guard let token = try? await container.credentialsManager.loadOrCreateMCPToken() else { return }
                    _ = try? await container.mcpServer.start(
                        bindHost: mcpCfg.bindHost,
                        port: mcpCfg.port,
                        authToken: token,
                        requireAuth: mcpCfg.requireAuth
                    )
                }
            }
            await container.httpClient.updateProxy(container.appSettingsState.snapshot.proxy)
            AniL10n.setLanguageOverride(container.appSettingsState.snapshot.ui.appLanguageTag)
            if !openedTorrentLink,
               let preferredTab = MainTab(rawValue: container.appSettingsState.snapshot.ui.initialTab),
               preferredTab != .search {
                router.selectedTab = preferredTab
            }
            Task {
                await container.mediaSourceManager.syncAllSubscriptions(force: false)
            }
            await container.sessionManager.restoreSession()
            if container.sessionManager.isSignedIn {
                await container.notificationBadgeManager.refresh()
                Task {
                    _ = await container.syncPeerFilterRules()
                }
            }
        }
    }

    private var activeShellSearchBinding: Binding<String> {
        switch router.selectedTab {
        case .downloads:
            return $downloadsSearchKeyword
        case .settings:
            return $settingsSearchKeyword
        case .exploration, .collection, .search:
            return $searchTabKeyword
        }
    }

    private var activeShellSearchPrompt: String {
        switch router.selectedTab {
        case .downloads:
            return "搜索下载内容"
        case .settings:
            return "在设置中搜索"
        case .exploration, .collection, .search:
            return "搜索番剧名称或标签"
        }
    }

    @State private var canCheckOnWiFi = false

    private var shouldCheckSources: Bool {
        let prefs = container.appSettingsState.snapshot.mediaSelector
        return scenePhase == .active && canCheckOnWiFi && prefs.automaticSourceChecks && prefs.learnSourceQuality
    }

    private func monitorSourceNetwork() async {
        #if canImport(Network)
        let monitor = NWPathMonitor()
        let updates = AsyncStream<Bool>(bufferingPolicy: .bufferingNewest(1)) { continuation in
            monitor.pathUpdateHandler = { path in
                continuation.yield(path.status == .satisfied && path.usesInterfaceType(.wifi)
                                   && !path.isExpensive && !path.isConstrained)
            }
            monitor.start(queue: DispatchQueue.global(qos: .utility))
        }
        defer { monitor.cancel() }
        for await allowed in updates { canCheckOnWiFi = allowed }
        #endif
    }

    private func checkSourcesWhileActive() async {
        guard shouldCheckSources else { return }
        let manager = container.mediaSourceManager
        do {
            try await Task.sleep(for: .seconds(20))
            while !Task.isCancelled && shouldCheckSources {
                let sources = await manager.activeMediaSources()
                await manager.discovery.checkDueSources(sources)
                try await Task.sleep(for: .seconds(180))
            }
        } catch { return }
    }


    @ViewBuilder
    private var compactShell: some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            TabView(selection: $router.selectedTab) {
                Tab(MainTab.exploration.title, systemImage: MainTab.exploration.systemImage, value: MainTab.exploration) {
                    tabStack(for: .exploration)
                }
                Tab(MainTab.collection.title, systemImage: MainTab.collection.systemImage, value: MainTab.collection) {
                    tabStack(for: .collection)
                }
                Tab(MainTab.downloads.title, systemImage: MainTab.downloads.systemImage, value: MainTab.downloads) {
                    NavigationStack(path: router.bindingForTab(.downloads)) {
                        DownloadsRootView(
                            container: container,
                            externalSearchQuery: $downloadsSearchKeyword,
                            incomingTorrentURL: $incomingTorrentURL,
                            onOpenCacheDetail: { router.push(.cacheDetail(cacheId: $0)) },
                            onOpenSchedule: { router.push(.schedule) },
                            onOpenNotifications: { router.push(.notifications) },
                            onOpenAccountSettings: { router.push(.settings(tab: .profile)) },
                            onPlayLocalVideo: { url, title in
                                router.push(.localVideo(url: url, title: title))
                            }
                        )
                        .navigationDestination(for: AppRoute.self, destination: destinationView(for:))
                    }
                }
                Tab(MainTab.settings.title, systemImage: MainTab.settings.systemImage, value: MainTab.settings) {
                    NavigationStack(path: router.bindingForTab(.settings)) {
                        SettingsRootView(
                            initialTab: nil,
                            container: container,
                            externalSearchQuery: $settingsSearchKeyword,
                            onOpenLogin: { router.push(.emailLoginStart) },
                            onOpenQRScan: { router.push(.qrLoginScan) },
                            onOpenBangumiMerge: { router.push(.bangumiMerge) },
                            onOpenPlaybackHistory: { router.push(.playbackHistory) },
                            onOpenWatchTogether: { isWatchTogetherPresented = true },
                            onOpenEditSource: { factoryID, instanceID in
                                router.push(.editMediaSource(factoryId: factoryID, mediaSourceInstanceId: instanceID))
                            }
                        )
                        .navigationDestination(for: AppRoute.self, destination: destinationView(for:))
                    }
                }
                Tab(value: MainTab.search, role: .search) {
                    NavigationStack(path: router.bindingForTab(.search)) {
                        SubjectSearchView(
                            container: container,
                            externalKeyword: $searchTabKeyword,
                            onOpenSubject: { router.push(.subjectDetail(subjectId: $0)) }
                        )
                        .navigationDestination(for: AppRoute.self, destination: destinationView(for:))
                    }
                }
            }
            .searchable(text: activeShellSearchBinding, prompt: activeShellSearchPrompt)
            .tabViewSearchActivation(.searchTabSelection)
            .tabBarMinimizeBehavior(.onScrollDown)
            .onChange(of: searchTabKeyword) { _, newValue in
                if !newValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
                   router.selectedTab != .search {
                    router.selectedTab = .search
                }
            }
        } else if #available(iOS 18.0, *) {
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
                    NavigationStack(path: router.bindingForTab(.search)) {
                        SubjectSearchView(
                            container: container,
                            externalKeyword: $searchTabKeyword,
                            onOpenSubject: { router.push(.subjectDetail(subjectId: $0)) }
                        )
                        .navigationDestination(for: AppRoute.self, destination: destinationView(for:))
                    }
                    .searchable(text: $searchTabKeyword, prompt: "搜索番剧名称或标签")
                }
            }
        } else {
            legacyCompactTabView
        }
        #else
        legacyCompactTabView
        #endif
    }

    private var legacyCompactTabView: some View {
        TabView(selection: $router.selectedTab) {
            ForEach(MainTab.allCases) { tab in
                tabStack(for: tab)
                    .tabItem {
                        Label(tab.title, systemImage: tab.systemImage)
                    }
                    .tag(tab)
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
            onOpenSearch: {
                router.selectedTab = .search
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
            incomingTorrentURL: $incomingTorrentURL,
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
                    toastCenter.show("登录成功", systemImage: "checkmark.circle.fill")
                }
            )
        case .oauthAuthorize(let provider, let isBind):
            OAuthAuthorizeView(
                provider: provider,
                isBind: isBind,
                sessionManager: container.sessionManager,
                onAuthenticated: {
                    router.popToRoot()
                    toastCenter.show("授权完成", systemImage: "checkmark.circle.fill")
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
                    toastCenter.show("设备登录已更新")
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
                onOpenCommentThread: { episodeID, commentID in
                    router.push(.commentThread(
                        target: .episode(subjectId: subjectId, episodeId: episodeID),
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
