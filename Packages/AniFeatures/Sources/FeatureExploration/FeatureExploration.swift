import AniAPI
import AniCore
import AniDesignSystem
import AniDomain
import Combine
import SwiftUI

@MainActor
@Observable
public final class ExplorationViewModel {
    public private(set) var trending: [AniTrendingSubject] = []
    public private(set) var continueWatching: [AniSubjectCollection] = []
    public private(set) var recommendations: [AniSubjectRecommendation] = []
    public private(set) var isLoading = false
    public private(set) var errorMessage: String?

    private let container: AppContainer

    public init(container: AppContainer) {
        self.container = container
    }

    public func load(force: Bool = false) async {
        if !force && !trending.isEmpty { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }

        do {
            async let trendsTask = container.api.trends.getTrends()
            async let recTask = container.api.home.getHomeRecommendations(offset: 0, limit: 24)
            let (trendsRes, recRes) = try await (trendsTask, recTask)
            trending = trendsRes.trendingSubjects
            recommendations = recRes.items.filter { !$0.isAdvertisement }

            if container.sessionManager.isSignedIn {
                if let doing = try? await container.api.subjects.getSubjectCollections(offset: 0, limit: 12, type: .doing) {
                    continueWatching = doing.items
                }
            } else {
                continueWatching = []
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

public struct ExplorationRootView: View {
    private let container: AppContainer
    private let onOpenSubject: (Int) -> Void
    private let onOpenSearch: () -> Void
    private let onOpenSchedule: () -> Void
    private let onOpenTrending: () -> Void
    private let onOpenNotifications: () -> Void
    private let onOpenAccountSettings: () -> Void

    #if os(iOS)
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    #endif
    @State private var viewModel: ExplorationViewModel
    @State private var trendingCarouselIndex = 0
    @State private var isUserDraggingTrending = false
    private let trendingAutoScrollTimer = Timer.publish(every: 3.2, on: .main, in: .common).autoconnect()

    private var visibleContinueWatching: [AniSubjectCollection] {
        viewModel.continueWatching.filter { !shouldHideNSFW($0.nsfw) }
    }

    private func displayTitle(cn: String, original: String) -> String {
        if container.appSettingsState.snapshot.ui.useOriginalTitle, !original.isEmpty {
            return original
        }
        return cn.isEmpty ? original : cn
    }

    private func shouldBlurNSFW(_ isNSFW: Bool) -> Bool {
        isNSFW && container.appSettingsState.snapshot.ui.nsfwMode == .blur
    }

    private func shouldHideNSFW(_ isNSFW: Bool) -> Bool {
        isNSFW && container.appSettingsState.snapshot.ui.nsfwMode == .hide
    }

    private var recommendationColumns: [GridItem] {
        #if os(iOS)
        if horizontalSizeClass == .regular {
            return [GridItem(.adaptive(minimum: 128, maximum: 164), spacing: 14)]
        }
        #endif
        return [
            GridItem(.flexible(), spacing: 10),
            GridItem(.flexible(), spacing: 10),
            GridItem(.flexible(), spacing: 10),
        ]
    }

    public init(
        container: AppContainer,
        onOpenSubject: @escaping (Int) -> Void = { _ in },
        onOpenSearch: @escaping () -> Void = {},
        onOpenSchedule: @escaping () -> Void = {},
        onOpenTrending: @escaping () -> Void = {},
        onOpenNotifications: @escaping () -> Void = {},
        onOpenAccountSettings: @escaping () -> Void = {}
    ) {
        self.container = container
        self.onOpenSubject = onOpenSubject
        self.onOpenSearch = onOpenSearch
        self.onOpenSchedule = onOpenSchedule
        self.onOpenTrending = onOpenTrending
        self.onOpenNotifications = onOpenNotifications
        self.onOpenAccountSettings = onOpenAccountSettings
        self._viewModel = State(initialValue: ExplorationViewModel(container: container))
    }

    public var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                if viewModel.isLoading && viewModel.trending.isEmpty {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 240)
                } else if let error = viewModel.errorMessage, viewModel.trending.isEmpty {
                    LoadErrorCardView(message: error) {
                        Task { await viewModel.load(force: true) }
                    }
                    .padding(.top, 48)
                    .padding(.horizontal, 16)
                } else {
                    if !viewModel.trending.isEmpty {
                        trendingSection
                    }
                    if !visibleContinueWatching.isEmpty {
                        continueWatchingSection
                    }
                    if !viewModel.recommendations.isEmpty {
                        recommendationsSection
                            .padding(.horizontal, 16)
                    }
                }
            }
            .padding(.top, 8)
            .padding(.bottom, 24)
            .frame(maxWidth: AniDesignTokens.maxWideContentWidth)
            .frame(maxWidth: .infinity)
        }
        .refreshable {
            await viewModel.load(force: true)
        }
        .navigationTitle(AniL10n.string(forKey: "exploration_title", fallback: "Explore"))
        #if os(iOS)
        .navigationBarTitleDisplayMode(.large)
        #endif
        .toolbar {
            #if os(iOS)
            ToolbarItem(placement: .topBarLeading) {
                Button(action: onOpenSchedule) {
                    Image(systemName: "calendar")
                        .font(.system(size: 16, weight: .semibold))
                }
                .accessibilityLabel("新番表")
            }
            ToolbarItemGroup(placement: .topBarTrailing) {
                Button(action: onOpenNotifications) {
                    ZStack(alignment: .topTrailing) {
                        Image(systemName: "bell")
                            .font(.system(size: 16, weight: .semibold))
                        if container.notificationBadgeManager.hasUnread {
                            Circle()
                                .fill(.red)
                                .frame(width: 8, height: 8)
                                .offset(x: 2, y: -2)
                        }
                    }
                }
                .accessibilityLabel(AniL10n.string(forKey: "notification_title", fallback: "Notifications"))

                Button(action: onOpenAccountSettings) {
                    accountAvatarBadge
                }
                .accessibilityLabel(AniL10n.string(forKey: "settings_tab_account", fallback: "Account"))
            }
            #else
            ToolbarItemGroup(placement: .automatic) {
                Button(action: onOpenSchedule) { Image(systemName: "calendar") }
                Button(action: onOpenNotifications) { Image(systemName: "bell") }
                Button(action: onOpenAccountSettings) { accountAvatarBadge }
            }
            #endif
        }
        .task {
            await viewModel.load()
        }
    }

    @ViewBuilder
    private var accountAvatarBadge: some View {
        if let user = container.sessionManager.currentUser,
           let avatarURL = user.smallAvatar ?? user.mediumAvatar,
           !avatarURL.isEmpty {
            AniAsyncImage(urlString: avatarURL, contentMode: .fill)
                .frame(width: 30, height: 30)
                .clipShape(Circle())
                .overlay(Circle().stroke(Color.accentColor.opacity(0.65), lineWidth: 1.5))
        } else {
            Image(systemName: container.sessionManager.isSignedIn ? "person.crop.circle.fill" : "person.crop.circle")
                .font(.system(size: 20, weight: .medium))
                .foregroundStyle(container.sessionManager.isSignedIn ? Color.accentColor : Color.primary)
        }
    }

    private var trendingSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(AniL10n.string(forKey: "exploration_trending_ranking", fallback: "Trending"))
                    .font(.title3.bold())
                Spacer()
                Button(action: onOpenTrending) {
                    HStack(spacing: 2) {
                        Text(AniL10n.string(forKey: "exploration_trending_more", fallback: "More"))
                        Image(systemName: "chevron.right")
                            .font(.caption.weight(.semibold))
                    }
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)

            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(Array(viewModel.trending.enumerated()), id: \.element.bangumiId) { idx, item in
                            Button {
                                onOpenSubject(item.bangumiId)
                            } label: {
                                SubjectCoverCardView(
                                    title: item.nameCn,
                                    imageURL: item.imageLarge,
                                    rankBadge: idx + 1
                                )
                                .frame(width: 112)
                            }
                            .buttonStyle(.plain)
                            .id(idx)
                        }
                    }
                    .padding(.horizontal, 16)
                }
                .simultaneousGesture(
                    DragGesture(minimumDistance: 8)
                        .onChanged { _ in isUserDraggingTrending = true }
                        .onEnded { _ in isUserDraggingTrending = false }
                )
                .onReceive(trendingAutoScrollTimer) { _ in
                    guard !isUserDraggingTrending, viewModel.trending.count > 1 else { return }
                    trendingCarouselIndex = (trendingCarouselIndex + 1) % viewModel.trending.count
                    withAnimation(.easeInOut(duration: 0.55)) {
                        proxy.scrollTo(trendingCarouselIndex, anchor: .leading)
                    }
                }
            }
        }
    }

    private var continueWatchingSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(AniL10n.string(forKey: "exploration_continue_watching", fallback: "Continue Watching"))
                .font(.title3.bold())
                .padding(.horizontal, 16)
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(alignment: .top, spacing: 12) {
                    ForEach(visibleContinueWatching, id: \.id) { subject in
                        Button {
                            onOpenSubject(Int(subject.id))
                        } label: {
                            let mainEps = subject.episodes.filter { $0.type == .main }
                            let trackedEps = mainEps.isEmpty ? subject.episodes : mainEps
                            let watched = trackedEps.filter { $0.collectionType == .done }.count
                            SubjectCoverCardView(
                                title: displayTitle(cn: subject.nameCn, original: subject.name),
                                subtitle: "\(watched)/\(trackedEps.count) 话",
                                imageURL: subject.imageLarge,
                                ratingText: subject.score,
                                blurNSFW: shouldBlurNSFW(subject.nsfw)
                            )
                            .frame(width: 112)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    private var recommendationsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(AniL10n.string(forKey: "exploration_recommendations", fallback: "Recommendations"))
                .font(.title3.bold())
            LazyVGrid(columns: recommendationColumns, alignment: .leading, spacing: 14) {
                ForEach(Array(viewModel.recommendations.enumerated()), id: \.offset) { _, item in
                    Button {
                        if let subjectId = item.subjectId {
                            onOpenSubject(Int(subjectId))
                        }
                    } label: {
                        SubjectCoverCardView(
                            title: displayTitle(cn: item.subjectNameCn, original: item.subjectName),
                            subtitle: item.desc1,
                            imageURL: item.imageUrl,
                            reserveSubtitleSpace: true
                        )
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }
}

/// Paginated trending ranking screen (`NavRoutes.TrendingRanking`).
public struct TrendingRankingView: View {
    private let container: AppContainer
    private let onOpenSubject: (Int) -> Void

    @State private var items: [AniTrendingRankingItem] = []
    @State private var isLoading = false
    @State private var hasMore = true
    @State private var errorMessage: String?

    public init(container: AppContainer, onOpenSubject: @escaping (Int) -> Void) {
        self.container = container
        self.onOpenSubject = onOpenSubject
    }

    private var visibleItems: [AniTrendingRankingItem] {
        items.filter { !shouldHideNSFW($0.subject.nsfw) }
    }

    private func displayTitle(cn: String, original: String) -> String {
        if container.appSettingsState.snapshot.ui.useOriginalTitle, !original.isEmpty {
            return original
        }
        return cn.isEmpty ? original : cn
    }

    private func shouldBlurNSFW(_ isNSFW: Bool) -> Bool {
        isNSFW && container.appSettingsState.snapshot.ui.nsfwMode == .blur
    }

    private func shouldHideNSFW(_ isNSFW: Bool) -> Bool {
        isNSFW && container.appSettingsState.snapshot.ui.nsfwMode == .hide
    }

    public var body: some View {
        List {
            ForEach(visibleItems, id: \.subject.id) { item in
                Button {
                    onOpenSubject(Int(item.subject.id))
                } label: {
                    HStack(spacing: 12) {
                        Text("#\(item.trendingRank)")
                            .font(.headline.monospacedDigit())
                            .foregroundStyle(item.trendingRank <= 3 ? Color.accentColor : .secondary)
                            .frame(width: 36, alignment: .leading)

                        AniAsyncImage(urlString: item.subject.imageLarge, blurNSFW: shouldBlurNSFW(item.subject.nsfw))
                            .frame(width: 56, height: 80)
                            .clipShape(RoundedRectangle(cornerRadius: 8))

                        VStack(alignment: .leading, spacing: 4) {
                            Text(displayTitle(cn: item.subject.nameCn, original: item.subject.name))
                                .font(.headline)
                                .lineLimit(2)
                            HStack(spacing: 8) {
                                if let score = item.subject.score {
                                    Label(score, systemImage: "star.fill")
                                        .font(.caption)
                                        .foregroundStyle(.orange)
                                }
                                Label("\(item.heat)", systemImage: "flame.fill")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Text(item.subject.airDate)
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
                .buttonStyle(.plain)
                .onAppear {
                    if item.subject.id == visibleItems.last?.subject.id && hasMore && !isLoading {
                        Task { await loadMore() }
                    }
                }
            }

            if isLoading {
                ProgressView()
                    .frame(maxWidth: .infinity)
            }
        }
        .overlay {
            if let errorMessage, items.isEmpty {
                LoadErrorCardView(message: errorMessage) {
                    Task { await loadMore(reset: true) }
                }
            }
        }
        .refreshable {
            await loadMore(reset: true)
        }
        .navigationTitle(AniL10n.string(forKey: "exploration_trending_ranking", fallback: "Trending Ranking"))
        .task {
            if items.isEmpty {
                await loadMore(reset: true)
            }
        }
    }

    private func loadMore(reset: Bool = false) async {
        guard !isLoading else { return }
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let offset = reset ? 0 : items.count
            let page = try await container.api.trends.getTrendingSubjects(offset: offset, limit: 20)
            if reset {
                items = page.items
            } else {
                items.append(contentsOf: page.items)
            }
            hasMore = items.count < Int(page.total)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Weekly airing anime schedule screen (`NavRoutes.Schedule`).
public struct ScheduleView: View {
    private let container: AppContainer
    private let onOpenSubject: (Int) -> Void
    private let onOpenEpisode: (_ subjectID: Int, _ episodeID: Int) -> Void

    @State private var days: [AniAiringScheduleForDate] = []
    @State private var selectedDate: String = ""
    @State private var availableSeasons: [AniAnimeSeasonId] = []
    @State private var selectedSeasonID: String? = nil
    @State private var seasonEntries: [AniOnAirAnimeInfo] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    public init(
        container: AppContainer,
        onOpenSubject: @escaping (Int) -> Void,
        onOpenEpisode: @escaping (_ subjectID: Int, _ episodeID: Int) -> Void
    ) {
        self.container = container
        self.onOpenSubject = onOpenSubject
        self.onOpenEpisode = onOpenEpisode
    }

    public var body: some View {
        VStack(spacing: 0) {
            if selectedSeasonID != nil {
                if isLoading && seasonEntries.isEmpty {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let errorMessage, seasonEntries.isEmpty {
                    LoadErrorCardView(message: errorMessage) {
                        if let selectedSeasonID {
                            Task { await loadSeason(selectedSeasonID) }
                        }
                    }
                } else if seasonEntries.isEmpty {
                    ContentUnavailableView("暂无番剧", systemImage: "calendar")
                } else {
                    List(seasonEntries, id: \.bangumiId) { entry in
                        Button {
                            onOpenSubject(entry.bangumiId)
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.name)
                                    .font(.headline)
                                    .lineLimit(2)
                                if !entry.aliases.isEmpty {
                                    Text(entry.aliases.joined(separator: " / "))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(2)
                                }
                                if let begin = entry.begin, !begin.isEmpty {
                                    Text(begin)
                                        .font(.caption2)
                                        .foregroundStyle(.tertiary)
                                }
                            }
                            .padding(.vertical, 4)
                        }
                        .buttonStyle(.plain)
                    }
                }
            } else {
                if !days.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(days, id: \.date) { day in
                                Button {
                                    selectedDate = day.date
                                } label: {
                                    Text(day.date)
                                        .font(.subheadline.weight(selectedDate == day.date ? .semibold : .regular))
                                        .padding(.horizontal, 12)
                                        .padding(.vertical, 6)
                                        .background(
                                            selectedDate == day.date ? Color.accentColor : Color.secondary.opacity(0.12),
                                            in: Capsule()
                                        )
                                        .foregroundStyle(selectedDate == day.date ? .white : .primary)
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding()
                    }
                    Divider()
                }

                if isLoading && days.isEmpty {
                    ProgressView()
                        .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else if let errorMessage, days.isEmpty {
                    LoadErrorCardView(message: errorMessage) {
                        Task { await load() }
                    }
                } else if let activeDay = days.first(where: { $0.date == selectedDate }) ?? days.first {
                    List(activeDay.list, id: \.episode.episodeId) { entry in
                        HStack(spacing: 12) {
                            AniAsyncImage(urlString: entry.subject.imageLarge)
                                .frame(width: 52, height: 74)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                                .onTapGesture {
                                    onOpenSubject(Int(entry.subject.subjectId))
                                }

                            VStack(alignment: .leading, spacing: 4) {
                                Text(entry.subject.nameCn.isEmpty ? entry.subject.name : entry.subject.nameCn)
                                    .font(.headline)
                                    .lineLimit(2)
                                Text("第 \(entry.episode.sort) 话 \(entry.episode.nameCn.isEmpty ? entry.episode.name : entry.episode.nameCn)")
                                    .font(.subheadline)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                                Text(entry.airingTime)
                                    .font(.caption)
                                    .foregroundStyle(.tertiary)
                            }

                            Spacer()

                            Button {
                                onOpenEpisode(Int(entry.subject.subjectId), Int(entry.episode.episodeId))
                            } label: {
                                Image(systemName: "play.circle.fill")
                                    .font(.title2)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Menu("季度") {
                    Button {
                        selectedSeasonID = nil
                        seasonEntries = []
                        errorMessage = nil
                    } label: {
                        if selectedSeasonID == nil {
                            Label("最新放送表", systemImage: "checkmark")
                        } else {
                            Text("最新放送表")
                        }
                    }
                    ForEach(Array(availableSeasons.prefix(16)), id: \.id) { s in
                        Button {
                            Task { await loadSeason(s.id) }
                        } label: {
                            let title = "\(s.year) \(s.season.rawValue)"
                            if selectedSeasonID == s.id {
                                Label(title, systemImage: "checkmark")
                            } else {
                                Text(title)
                            }
                        }
                    }
                }
            }
        }
        .navigationTitle(AniL10n.string(forKey: "schedule_title", fallback: "新番表"))
        .task {
            await load()
        }
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        let formatter = DateFormatter()
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.dateFormat = "yyyy-MM-dd"
        let today = formatter.string(from: Date())
        let tz = TimeZone.current.identifier
        availableSeasons = (try? await container.api.schedule.getAnimeSeasons())?.list ?? []
        do {
            let schedule = try await container.api.schedule.getLatestAiringSchedule(today: today, timeZone: tz)
            days = schedule.list
            if selectedDate.isEmpty {
                selectedDate = days.first(where: { $0.date == today })?.date ?? days.first?.date ?? ""
            }
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadSeason(_ seasonID: String) async {
        selectedSeasonID = seasonID
        seasonEntries = []
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let schedule = try await container.api.schedule.getAnimeSeason(seasonId: seasonID)
            seasonEntries = schedule.list
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Keyword & tag subject search screen backed by SQLite `search_history`.
public struct SubjectSearchView: View {
    private let container: AppContainer
    private let externalKeyword: Binding<String>?
    private let bottomSearchBar: Bool
    private let onClose: (() -> Void)?
    private let onOpenSubject: (Int) -> Void

    @FocusState private var isBottomSearchFocused: Bool
    @State private var localKeyword: String
    @State private var tags: [String]
    @State private var sortBy: AniSubjectSearchSortBy = .relevance
    @State private var selectedYear: String = ""
    @State private var minRating: String = ""
    @State private var nsfwFilter: AniNsfwFilter = .exclude
    @State private var results: [AniSubjectSearch] = []
    @State private var recentQueries: [String] = []
    @State private var isSearching = false
    @State private var hasMore = true
    @State private var isLoadingMore = false
    @State private var errorMessage: String?

    private var activeKeyword: String {
        externalKeyword?.wrappedValue ?? localKeyword
    }

    private var activeKeywordBinding: Binding<String> {
        externalKeyword ?? $localKeyword
    }

    private func setActiveKeyword(_ value: String) {
        if let externalKeyword {
            externalKeyword.wrappedValue = value
        } else {
            localKeyword = value
        }
    }

    private var visibleResults: [AniSubjectSearch] {
        results.filter { !shouldHideNSFW($0.nsfw) }
    }

    private func displayTitle(cn: String, original: String) -> String {
        if container.appSettingsState.snapshot.ui.useOriginalTitle, !original.isEmpty {
            return original
        }
        return cn.isEmpty ? original : cn
    }

    private func shouldBlurNSFW(_ isNSFW: Bool) -> Bool {
        isNSFW && container.appSettingsState.snapshot.ui.nsfwMode == .blur
    }

    private func shouldHideNSFW(_ isNSFW: Bool) -> Bool {
        isNSFW && container.appSettingsState.snapshot.ui.nsfwMode == .hide
    }

    public init(
        container: AppContainer,
        initialKeyword: String? = nil,
        initialTags: [String] = [],
        externalKeyword: Binding<String>? = nil,
        bottomSearchBar: Bool = false,
        onClose: (() -> Void)? = nil,
        onOpenSubject: @escaping (Int) -> Void
    ) {
        self.container = container
        self.externalKeyword = externalKeyword
        self.bottomSearchBar = bottomSearchBar
        self.onClose = onClose
        self.onOpenSubject = onOpenSubject
        self._localKeyword = State(initialValue: initialKeyword ?? "")
        self._tags = State(initialValue: initialTags)
    }

    public var body: some View {
        searchListContent
            .safeAreaInset(edge: .top, spacing: 0) {
                VStack(spacing: 0) {
                    filterChipBar
                    Divider()
                }
                .background(.bar)
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if bottomSearchBar {
                    bottomExpandedSearchBar
                }
            }
            .modifier(ConditionalStandaloneSearchableModifier(
                enabled: !bottomSearchBar && externalKeyword == nil,
                text: $localKeyword,
                prompt: "搜索番剧名称或标签"
            ))
            .onSubmit(of: .search) {
                Task { await performSearch(reset: true, recordHistory: true) }
            }
            .task(id: activeKeyword) {
                let trimmed = activeKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
                if trimmed.isEmpty && tags.isEmpty && selectedYear.isEmpty && minRating.isEmpty {
                    results = []
                    errorMessage = nil
                    return
                }
                if !trimmed.isEmpty {
                    try? await Task.sleep(for: .milliseconds(350))
                    guard !Task.isCancelled else { return }
                }
                await performSearch(reset: true, recordHistory: false)
            }
            .toolbar {
                ToolbarItem(placement: .automatic) {
                    Menu {
                        ForEach(AniSubjectSearchSortBy.allCases, id: \.self) { option in
                            Button {
                                sortBy = option
                                Task { await performSearch(reset: true) }
                            } label: {
                                if sortBy == option {
                                    Label(searchSortLabel(option), systemImage: "checkmark")
                                } else {
                                    Text(searchSortLabel(option))
                                }
                            }
                        }
                    } label: {
                        Image(systemName: "arrow.up.arrow.down")
                    }
                }
                #if os(iOS)
                if bottomSearchBar {
                    ToolbarItemGroup(placement: .keyboard) {
                        Spacer()
                        Button {
                            isBottomSearchFocused = false
                        } label: {
                            Label("收起键盘", systemImage: "keyboard.chevron.compact.down")
                        }
                    }
                }
                #endif
            }
            .navigationTitle(AniL10n.string(forKey: "exploration_search", fallback: "搜索"))
            #if os(iOS)
            .navigationBarTitleDisplayMode(bottomSearchBar ? .inline : .automatic)
            #endif
            .task {
                await loadHistory()
                if bottomSearchBar && activeKeyword.isEmpty && results.isEmpty {
                    try? await Task.sleep(for: .milliseconds(80))
                    isBottomSearchFocused = true
                }
                if !activeKeyword.isEmpty || !tags.isEmpty {
                    await performSearch(reset: true)
                }
            }
    }

    private var bottomExpandedSearchBar: some View {
        HStack(spacing: 10) {
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.secondary)

                TextField("搜索番剧名称或标签", text: activeKeywordBinding)
                    .font(.body)
                    .focused($isBottomSearchFocused)
                    .submitLabel(.search)
                    .autocorrectionDisabled()
                    #if os(iOS)
                    .textInputAutocapitalization(.never)
                    #endif
                    .onSubmit {
                        isBottomSearchFocused = false
                        Task { await performSearch(reset: true, recordHistory: true) }
                    }

                if !activeKeyword.isEmpty {
                    Button {
                        setActiveKeyword("")
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .font(.system(size: 16))
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("清空搜索词")
                }
            }
            .padding(.horizontal, 16)
            .frame(height: 50)
            .modifier(SearchBarGlassModifier(isCircle: false))

            if let onClose {
                Button {
                    isBottomSearchFocused = false
                    onClose()
                } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.primary)
                        .frame(width: 50, height: 50)
                }
                .buttonStyle(.plain)
                .modifier(SearchBarGlassModifier(isCircle: true))
                .accessibilityLabel("关闭搜索")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
        .padding(.bottom, 10)
    }

    private var searchListContent: some View {
        List {
            if !tags.isEmpty {
                Section("已选标签") {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(tags, id: \.self) { tag in
                                Button {
                                    tags.removeAll { $0 == tag }
                                    Task { await performSearch(reset: true) }
                                } label: {
                                    HStack(spacing: 4) {
                                        Text(tag)
                                        Image(systemName: "xmark.circle.fill")
                                    }
                                    .font(.caption)
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5)
                                    .background(Color.accentColor.opacity(0.18), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                }
            }

            if results.isEmpty && !isSearching && !recentQueries.isEmpty {
                Section("搜索历史") {
                    ForEach(recentQueries, id: \.self) { query in
                        Button {
                            setActiveKeyword(query)
                            Task { await performSearch(reset: true, recordHistory: true) }
                        } label: {
                            Label(query, systemImage: "clock")
                        }
                        .swipeActions {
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
                }
            }

            if isSearching && results.isEmpty {
                ProgressView()
                    .frame(maxWidth: .infinity)
            } else if let errorMessage, results.isEmpty {
                LoadErrorCardView(message: errorMessage) {
                    Task { await performSearch(reset: true) }
                }
            } else {
                ForEach(visibleResults, id: \.id) { subject in
                    Button {
                        let q = activeKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !q.isEmpty {
                            Task { try? await container.searchHistoryRepository.recordQuery(q) }
                        }
                        onOpenSubject(Int(subject.id))
                    } label: {
                        HStack(alignment: .top, spacing: 12) {
                            AniAsyncImage(urlString: subject.imageLarge, blurNSFW: shouldBlurNSFW(subject.nsfw))
                                .frame(width: 64, height: 92)
                                .clipShape(RoundedRectangle(cornerRadius: 8))
                            VStack(alignment: .leading, spacing: 4) {
                                let primaryTitle = displayTitle(cn: subject.nameCn, original: subject.name)
                                let secondaryTitle = primaryTitle == subject.name ? subject.nameCn : subject.name
                                Text(primaryTitle)
                                    .font(.headline)
                                    .lineLimit(2)
                                if !secondaryTitle.isEmpty && secondaryTitle != primaryTitle {
                                    Text(secondaryTitle)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                                HStack(spacing: 8) {
                                    if let score = subject.score {
                                        Label(score, systemImage: "star.fill")
                                            .font(.caption)
                                            .foregroundStyle(.orange)
                                    }
                                    if let rank = subject.rank, rank > 0 {
                                        Text("#\(rank)")
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                    Text(subject.airDate)
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                                Text(subject.summary)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .lineLimit(2)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .onAppear {
                        if subject.id == visibleResults.last?.id && hasMore && !isLoadingMore && !isSearching {
                            Task { await loadMore() }
                        }
                    }
                }

                if isLoadingMore {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private var filterChipBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                Menu {
                    Button {
                        selectedYear = ""
                        hasMore = true
                        Task { await performSearch(reset: true) }
                    } label: {
                        menuOptionLabel("全部", isSelected: selectedYear.isEmpty)
                    }
                    ForEach((2018...2026).reversed(), id: \.self) { year in
                        let yearText = String(year)
                        Button {
                            selectedYear = yearText
                            hasMore = true
                            Task { await performSearch(reset: true) }
                        } label: {
                            menuOptionLabel(yearText, isSelected: selectedYear == yearText)
                        }
                    }
                } label: {
                    filterChipLabel(
                        title: selectedYear.isEmpty ? "年份" : "年份: \(selectedYear)",
                        isActive: !selectedYear.isEmpty
                    )
                }

                Menu {
                    Button {
                        minRating = ""
                        hasMore = true
                        Task { await performSearch(reset: true) }
                    } label: {
                        menuOptionLabel("全部", isSelected: minRating.isEmpty)
                    }
                    ForEach(["7", "8"], id: \.self) { rating in
                        Button {
                            minRating = rating
                            hasMore = true
                            Task { await performSearch(reset: true) }
                        } label: {
                            menuOptionLabel("\(rating)+", isSelected: minRating == rating)
                        }
                    }
                } label: {
                    filterChipLabel(
                        title: minRating.isEmpty ? "评分" : "评分: \(minRating)+",
                        isActive: !minRating.isEmpty
                    )
                }

                Menu {
                    Button {
                        nsfwFilter = .exclude
                        hasMore = true
                        Task { await performSearch(reset: true) }
                    } label: {
                        menuOptionLabel("隐藏 NSFW", isSelected: nsfwFilter == .exclude)
                    }
                    Button {
                        nsfwFilter = .include
                        hasMore = true
                        Task { await performSearch(reset: true) }
                    } label: {
                        menuOptionLabel("包含", isSelected: nsfwFilter == .include)
                    }
                    Button {
                        nsfwFilter = .only
                        hasMore = true
                        Task { await performSearch(reset: true) }
                    } label: {
                        menuOptionLabel("仅 NSFW", isSelected: nsfwFilter == .only)
                    }
                } label: {
                    filterChipLabel(
                        title: nsfwFilterTitle,
                        isActive: nsfwFilter != .exclude
                    )
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
    }

    private var nsfwFilterTitle: String {
        switch nsfwFilter {
        case .exclude: "分级: 隐藏 NSFW"
        case .include: "分级: 包含"
        case .only: "分级: 仅 NSFW"
        }
    }

    private func searchSortLabel(_ sort: AniSubjectSearchSortBy) -> String {
        switch sort {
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

    @ViewBuilder
    private func menuOptionLabel(_ title: String, isSelected: Bool) -> some View {
        if isSelected {
            Label(title, systemImage: "checkmark")
        } else {
            Text(title)
        }
    }

    private func filterChipLabel(title: String, isActive: Bool) -> some View {
        HStack(spacing: 4) {
            Text(title)
            Image(systemName: "chevron.down")
                .font(.caption2)
        }
        .font(.caption.weight(isActive ? .semibold : .regular))
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            isActive ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.12),
            in: Capsule()
        )
        .foregroundStyle(isActive ? Color.accentColor : Color.primary)
    }

    private func loadHistory() async {
        recentQueries = (try? await container.searchHistoryRepository.recentQueries().map(\.content)) ?? []
    }

    private var canSearch: Bool {
        let trimmed = activeKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        return !trimmed.isEmpty || !tags.isEmpty || !selectedYear.isEmpty || !minRating.isEmpty
    }

    private func fetchSearchPage(query: String, offset: Int) async throws -> [AniSubjectSearch] {
        let response = try await container.api.subjects.searchSubjects(
            q: query,
            offset: offset,
            limit: 30,
            tags: tags.isEmpty ? nil : tags,
            airDates: selectedYear.isEmpty ? nil : [">=\(selectedYear)-01-01", "<=\(selectedYear)-12-31"],
            ratings: minRating.isEmpty ? nil : [">=\(minRating)"],
            includeNsfw: nsfwFilter,
            sortBy: sortBy
        )
        return response.items
    }

    private func performSearch(reset: Bool = true, recordHistory: Bool = true) async {
        let trimmed = activeKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canSearch else {
            if reset {
                results = []
                hasMore = false
            }
            return
        }
        if reset {
            hasMore = true
        }
        isSearching = true
        errorMessage = nil
        defer { isSearching = false }
        if reset && recordHistory && !trimmed.isEmpty {
            try? await container.searchHistoryRepository.recordQuery(trimmed)
            await loadHistory()
        }
        do {
            let items = try await fetchSearchPage(query: trimmed, offset: 0)
            results = items
            hasMore = items.count >= 30
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadMore() async {
        let trimmed = activeKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard canSearch, hasMore, !isLoadingMore, !isSearching else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let items = try await fetchSearchPage(query: trimmed, offset: results.count)
            results.append(contentsOf: items)
            hasMore = items.count >= 30
        } catch is CancellationError {
            return
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct ConditionalStandaloneSearchableModifier: ViewModifier {
    let enabled: Bool
    @Binding var text: String
    let prompt: String

    func body(content: Content) -> some View {
        if enabled {
            #if os(iOS)
            content.searchable(
                text: $text,
                placement: .navigationBarDrawer(displayMode: .always),
                prompt: prompt
            )
            #else
            content.searchable(text: $text, prompt: prompt)
            #endif
        } else {
            content
        }
    }
}

private struct SearchBarGlassModifier: ViewModifier {
    let isCircle: Bool

    func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 26.0, *) {
            if isCircle {
                content.glassEffect(.regular.interactive(), in: .circle)
            } else {
                content.glassEffect(.regular.interactive(), in: .capsule)
            }
        } else {
            fallbackSurface(content)
        }
        #else
        fallbackSurface(content)
        #endif
    }

    @ViewBuilder
    private func fallbackSurface(_ content: Content) -> some View {
        if isCircle {
            content
                .background(.ultraThinMaterial, in: Circle())
                .overlay(Circle().stroke(Color.primary.opacity(0.12), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.14), radius: 12, y: 5)
        } else {
            content
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().stroke(Color.primary.opacity(0.12), lineWidth: 0.5))
                .shadow(color: .black.opacity(0.14), radius: 12, y: 5)
        }
    }
}
