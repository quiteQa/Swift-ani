import AniAPI
import AniCore
import AniDesignSystem
import AniDomain
import FeatureComment
import SwiftUI

public enum PersonDetailRole: String, Hashable, Sendable {
    case person
    case character
}

public extension AniCollectionType {
    var displayTitle: String {
        switch self {
        case .doing: AniL10n.string(forKey: "cache_filter_collection_doing", fallback: "在看")
        case .wish: AniL10n.string(forKey: "cache_filter_collection_wish", fallback: "想看")
        case .done: AniL10n.string(forKey: "cache_filter_collection_done", fallback: "看过")
        case .onHold: AniL10n.string(forKey: "cache_filter_collection_on_hold", fallback: "搁置")
        case .dropped: AniL10n.string(forKey: "cache_filter_collection_dropped", fallback: "抛弃")
        }
    }
}

/// Top-level Collections ("追番") tab with 5 collection status buckets and quick episode progress.
public struct CollectionsRootView: View {
    private let container: AppContainer
    private let onOpenSubject: (Int) -> Void
    private let onOpenEpisode: (_ subjectID: Int, _ episodeID: Int) -> Void
    private let onOpenLogin: () -> Void
    private let onOpenSchedule: () -> Void
    private let onOpenNotifications: () -> Void
    private let onOpenAccountSettings: () -> Void

    @State private var selectedType: AniCollectionType = .doing
    @State private var stats: AniSubjectCollectionCountStats?
    @State private var subjects: [AniSubjectCollection] = []
    @State private var isLoading = false
    @State private var hasMore = true
    @State private var isLoadingMore = false
    @State private var errorMessage: String?

    private var visibleSubjects: [AniSubjectCollection] {
        subjects.filter { !shouldHideNSFW($0.nsfw) }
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
        onOpenSubject: @escaping (Int) -> Void = { _ in },
        onOpenEpisode: @escaping (_ subjectID: Int, _ episodeID: Int) -> Void = { _, _ in },
        onOpenLogin: @escaping () -> Void = {},
        onOpenSchedule: @escaping () -> Void = {},
        onOpenNotifications: @escaping () -> Void = {},
        onOpenAccountSettings: @escaping () -> Void = {}
    ) {
        self.container = container
        self.onOpenSubject = onOpenSubject
        self.onOpenEpisode = onOpenEpisode
        self.onOpenLogin = onOpenLogin
        self.onOpenSchedule = onOpenSchedule
        self.onOpenNotifications = onOpenNotifications
        self.onOpenAccountSettings = onOpenAccountSettings
    }

    public var body: some View {
        Group {
            if !container.sessionManager.isSignedIn {
                ContentUnavailableView {
                    Label("请先登录", systemImage: "star.circle")
                } actions: {
                    Button(AniL10n.string(forKey: "login_sign_in", fallback: "登录"), action: onOpenLogin)
                        .buttonStyle(.borderedProminent)
                }
            } else {
                VStack(spacing: 0) {
                    statusPickerBar
                    Divider()
                    collectionList
                }
            }
        }
        .navigationTitle(AniL10n.string(forKey: "subject_collection_page_title", fallback: "追番"))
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
                Button(action: onOpenAccountSettings) {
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
                    }
                }
            }
            #else
            ToolbarItemGroup(placement: .automatic) {
                Button(action: onOpenSchedule) { Image(systemName: "calendar") }
                Button(action: onOpenNotifications) { Image(systemName: "bell") }
                Button(action: onOpenAccountSettings) { Image(systemName: "person.crop.circle") }
            }
            #endif
        }
        .task(id: "\(container.sessionManager.isSignedIn)-\(selectedType.rawValue)") {
            guard container.sessionManager.isSignedIn else { return }
            await load()
        }
    }

    private var statusPickerBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(AniCollectionType.allCases, id: \.self) { type in
                    let count = countFor(type)
                    Button {
                        if selectedType != type {
                            subjects = []
                            hasMore = true
                            selectedType = type
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Text(type.displayTitle)
                            if let count {
                                Text("\(count)")
                                    .font(.caption2)
                                    .opacity(0.8)
                            }
                        }
                        .font(.subheadline.weight(selectedType == type ? .semibold : .regular))
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .background(
                            selectedType == type ? Color.accentColor : Color.secondary.opacity(0.12),
                            in: Capsule()
                        )
                        .foregroundStyle(selectedType == type ? .white : .primary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding()
        }
    }

    @ViewBuilder
    private var collectionList: some View {
        if isLoading && subjects.isEmpty {
            ProgressView()
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if let errorMessage, subjects.isEmpty {
            LoadErrorCardView(message: errorMessage) {
                Task { await load() }
            }
        } else if visibleSubjects.isEmpty {
            ContentUnavailableView("暂无番剧", systemImage: "tray")
        } else {
            List {
                ForEach(visibleSubjects, id: \.id) { subject in
                    let mainEpisodes = subject.episodes.filter { $0.type == .main }
                    let trackedEpisodes = mainEpisodes.isEmpty ? subject.episodes : mainEpisodes
                    let watched = trackedEpisodes.filter { $0.collectionType == .done }.count
                    let total = max(trackedEpisodes.count, 1)
                    let nextEp = trackedEpisodes.first { $0.collectionType != .done } ?? trackedEpisodes.last
                    let isAllWatched = !trackedEpisodes.isEmpty && watched >= trackedEpisodes.count

                    HStack(spacing: 12) {
                        Button {
                            onOpenSubject(Int(subject.id))
                        } label: {
                            HStack(spacing: 12) {
                                AniAsyncImage(urlString: subject.imageLarge, blurNSFW: shouldBlurNSFW(subject.nsfw))
                                    .frame(width: 60, height: 86)
                                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))

                                VStack(alignment: .leading, spacing: 6) {
                                    Text(displayTitle(cn: subject.nameCn, original: subject.name))
                                        .font(.headline)
                                        .foregroundStyle(.primary)
                                        .lineLimit(2)

                                    ProgressView(value: Double(watched), total: Double(total))
                                    Text("已看 \(watched) / \(trackedEpisodes.count) 话")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)

                        if let nextEp {
                            Button {
                                onOpenEpisode(Int(subject.id), Int(nextEp.episodeId))
                            } label: {
                                HStack(spacing: 4) {
                                    Image(systemName: isAllWatched ? "arrow.counterclockwise" : "play.fill")
                                        .font(.system(size: 10, weight: .semibold))
                                    Text(isAllWatched ? "重温" : "第 \(nextEp.sort) 话")
                                        .font(.caption.weight(.semibold).monospacedDigit())
                                        .lineLimit(1)
                                }
                                .fixedSize()
                            }
                            .buttonStyle(.borderedProminent)
                            .buttonBorderShape(.capsule)
                            .controlSize(.small)
                            .fixedSize()
                        }
                    }
                    .padding(.vertical, 4)
                    .onAppear {
                        if subject.id == visibleSubjects.last?.id && hasMore && !isLoadingMore && !isLoading {
                            Task { await loadMore() }
                        }
                    }
                }

                if isLoadingMore {
                    ProgressView()
                        .frame(maxWidth: .infinity)
                }
            }
            .refreshable {
                hasMore = true
                await load()
            }
        }
    }

    private func countFor(_ type: AniCollectionType) -> Int? {
        guard let stats else { return nil }
        switch type {
        case .wish: return stats.wish
        case .doing: return stats.doing
        case .done: return stats.done
        case .onHold: return stats.onHold
        case .dropped: return stats.dropped
        }
    }

    private func load() async {
        isLoading = true
        hasMore = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            async let statsTask = container.api.subjects.getSubjectCollectionStats()
            async let listTask = container.api.subjects.getSubjectCollections(offset: 0, limit: 50, type: selectedType)
            let (s, l) = try await (statsTask, listTask)
            stats = s
            subjects = l.items
            hasMore = !l.items.isEmpty && subjects.count < Int(l.total)
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func loadMore() async {
        guard !isLoading, !isLoadingMore, hasMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let page = try await container.api.subjects.getSubjectCollections(
                offset: subjects.count,
                limit: 50,
                type: selectedType
            )
            subjects.append(contentsOf: page.items)
            hasMore = !page.items.isEmpty && subjects.count < Int(page.total)
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
