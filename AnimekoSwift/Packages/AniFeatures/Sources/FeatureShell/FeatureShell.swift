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

/// Top-level main navigation tabs.
public enum MainTab: String, CaseIterable, Hashable, Identifiable, Sendable {
    case exploration
    case collection
    case downloads

    public var id: String { rawValue }

    public var systemImage: String {
        switch self {
        case .exploration: "safari"
        case .collection: "star"
        case .downloads: "arrow.down.circle"
        }
    }

    public var title: String {
        switch self {
        case .exploration: "Explore"
        case .collection: "Collections"
        case .downloads: "Downloads"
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

/// Observable router handling tab selection, navigation stacks, and `ani://` deep links.
@MainActor
@Observable
public final class AppRouter {
    public var selectedTab: MainTab = .exploration
    public var path: [AppRoute] = []

    public init() {}

    public func push(_ route: AppRoute) {
        path.append(route)
    }

    public func pop() {
        if !path.isEmpty {
            path.removeLast()
        }
    }

    public func popToRoot() {
        path.removeAll()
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

/// Adaptive root shell using TabView on compact displays and NavigationSplitView on wide displays.
public struct RootShellView: View {
    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif
    @State private var router: AppRouter
    @State private var toastCenter = ToastCenter()
    @State private var isProfileMenuPresented = false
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

    public var body: some View {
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
        .sheet(isPresented: $isProfileMenuPresented) {
            profileMenuSheet
        }
        .alert(
            "Bangumi Session Expired",
            isPresented: Binding(
                get: { container.sessionManager.isBangumiSessionExpiredPromptVisible },
                set: { if !$0 { container.sessionManager.dismissBangumiExpiredPrompt() } }
            )
        ) {
            Button("Re-authorize Bangumi") {
                container.sessionManager.dismissBangumiExpiredPrompt()
                router.push(.oauthAuthorize(provider: "bangumi", isBind: true))
            }
            Button("Later", role: .cancel) {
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
            await container.sessionManager.restoreSession()
            if container.sessionManager.isSignedIn {
                await container.notificationBadgeManager.refresh()
            }
        }
    }

    private var compactShell: some View {
        NavigationStack(path: $router.path) {
            TabView(selection: $router.selectedTab) {
                explorationTab
                    .tabItem { Label(MainTab.exploration.title, systemImage: MainTab.exploration.systemImage) }
                    .tag(MainTab.exploration)

                collectionsTab
                    .tabItem { Label(MainTab.collection.title, systemImage: MainTab.collection.systemImage) }
                    .tag(MainTab.collection)

                DownloadsRootView(
                    container: container,
                    onOpenCacheDetail: { router.push(.cacheDetail(cacheId: $0)) }
                )
                    .tabItem { Label(MainTab.downloads.title, systemImage: MainTab.downloads.systemImage) }
                    .tag(MainTab.downloads)
            }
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
                        router.push(.subjectSearch(keyword: nil, tags: []))
                    } label: {
                        Image(systemName: "magnifyingglass")
                    }
                    Button {
                        router.push(.settings(tab: .appearance))
                    } label: {
                        Image(systemName: "gearshape")
                    }
                }
            }
        } detail: {
            NavigationStack(path: $router.path) {
                tabRootView(for: router.selectedTab)
                    .navigationDestination(for: AppRoute.self, destination: destinationView(for:))
            }
        }
    }

    private var explorationTab: some View {
        ExplorationRootView(
            container: container,
            onOpenSubject: { router.push(.subjectDetail(subjectId: $0)) },
            onOpenSearch: { router.push(.subjectSearch(keyword: nil, tags: [])) },
            onOpenSchedule: { router.push(.schedule) },
            onOpenTrending: { router.push(.trendingRanking) },
            onOpenProfileMenu: { isProfileMenuPresented = true }
        )
    }

    private var collectionsTab: some View {
        CollectionsRootView(
            container: container,
            onOpenSubject: { router.push(.subjectDetail(subjectId: $0)) },
            onOpenEpisode: { router.push(.episodeDetail(subjectId: $0, episodeId: $1)) },
            onOpenLogin: { router.push(.emailLoginStart) },
            onOpenProfileMenu: { isProfileMenuPresented = true }
        )
    }

    @ViewBuilder
    private func tabRootView(for tab: MainTab) -> some View {
        switch tab {
        case .exploration:
            explorationTab
        case .collection:
            collectionsTab
        case .downloads:
            DownloadsRootView(
                container: container,
                onOpenCacheDetail: { router.push(.cacheDetail(cacheId: $0)) }
            )
        }
    }

    private var profileMenuSheet: some View {
        NavigationStack {
            List {
                Section {
                    if let user = container.sessionManager.currentUser {
                        HStack(spacing: 12) {
                            AniAsyncImage(urlString: user.mediumAvatar ?? user.smallAvatar)
                                .frame(width: 48, height: 48)
                                .clipShape(Circle())
                            VStack(alignment: .leading, spacing: 2) {
                                Text(user.nickname)
                                    .font(.headline)
                                if let bgm = user.bangumiUsername {
                                    Text("Bangumi: @\(bgm)")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    } else {
                        Button {
                            isProfileMenuPresented = false
                            router.push(.emailLoginStart)
                        } label: {
                            Label("Sign In / Register", systemImage: "person.badge.plus")
                        }
                    }
                }

                Section {
                    Button {
                        isProfileMenuPresented = false
                        router.push(.notifications)
                    } label: {
                        HStack {
                            Label("Notifications", systemImage: "bell")
                            Spacer()
                            if container.notificationBadgeManager.totalUnreadCount > 0 {
                                Text("\(container.notificationBadgeManager.totalUnreadCount)")
                                    .font(.caption.bold())
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 2)
                                    .background(.red, in: Capsule())
                                    .foregroundStyle(.white)
                            }
                        }
                    }

                    Button {
                        isProfileMenuPresented = false
                        router.push(.playbackHistory)
                    } label: {
                        Label("Playback History", systemImage: "clock.arrow.circlepath")
                    }

                    Button {
                        isProfileMenuPresented = false
                        router.push(.qrLoginScan)
                    } label: {
                        Label("Scan QR to Sign In Device", systemImage: "qrcode.viewfinder")
                    }

                    Button {
                        isProfileMenuPresented = false
                        router.push(.settings(tab: nil))
                    } label: {
                        Label(AniL10n.string(forKey: "settings"), systemImage: "gearshape")
                    }
                }

                if container.sessionManager.isSignedIn {
                    Section {
                        Button("Sign Out", role: .destructive) {
                            Task {
                                await container.sessionManager.signOut()
                                container.notificationBadgeManager.reset()
                                isProfileMenuPresented = false
                                toastCenter.show("Signed out")
                            }
                        }
                    }
                }
            }
            .navigationTitle("Account")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Close") { isProfileMenuPresented = false }
                }
            }
        }
        .presentationDetents([.medium, .large])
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
                onOpenSubject: { router.push(.subjectDetail(subjectId: $0)) }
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
                onOpenEditSource: { factoryID, instanceID in
                    router.push(.editMediaSource(factoryId: factoryID, mediaSourceInstanceId: instanceID))
                }
            )
        case .editMediaSource(let factoryId, let mediaSourceInstanceId):
            MediaSourceEditorView(factoryID: factoryId, instanceID: mediaSourceInstanceId)
        case .torrentPeerSettings:
            SettingsRootView(initialTab: .bitTorrent, container: container)
        }
    }
}
