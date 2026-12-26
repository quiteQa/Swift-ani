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
        case .doing: AniL10n.string(forKey: "cache_filter_collection_doing", fallback: "Watching")
        case .wish: AniL10n.string(forKey: "cache_filter_collection_wish", fallback: "Plan to Watch")
        case .done: AniL10n.string(forKey: "cache_filter_collection_done", fallback: "Completed")
        case .onHold: AniL10n.string(forKey: "cache_filter_collection_on_hold", fallback: "On Hold")
        case .dropped: AniL10n.string(forKey: "cache_filter_collection_dropped", fallback: "Dropped")
        }
    }
}

/// Top-level Collections ("追番") tab with 5 collection status buckets and quick episode progress.
public struct CollectionsRootView: View {
    private let container: AppContainer
    private let onOpenSubject: (Int) -> Void
    private let onOpenEpisode: (_ subjectID: Int, _ episodeID: Int) -> Void
    private let onOpenLogin: () -> Void
    private let onOpenProfileMenu: () -> Void

    @State private var selectedType: AniCollectionType = .doing
    @State private var stats: AniSubjectCollectionCountStats?
    @State private var subjects: [AniSubjectCollection] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    public init(
        container: AppContainer,
        onOpenSubject: @escaping (Int) -> Void = { _ in },
        onOpenEpisode: @escaping (_ subjectID: Int, _ episodeID: Int) -> Void = { _, _ in },
        onOpenLogin: @escaping () -> Void = {},
        onOpenProfileMenu: @escaping () -> Void = {}
    ) {
        self.container = container
        self.onOpenSubject = onOpenSubject
        self.onOpenEpisode = onOpenEpisode
        self.onOpenLogin = onOpenLogin
        self.onOpenProfileMenu = onOpenProfileMenu
    }

    public var body: some View {
        Group {
            if !container.sessionManager.isSignedIn {
                ContentUnavailableView {
                    Label("Sign In Required", systemImage: "star.circle")
                } description: {
                    Text("Sign in to view and sync your anime collections.")
                } actions: {
                    Button(AniL10n.string(forKey: "login_sign_in", fallback: "Sign In"), action: onOpenLogin)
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
        .navigationTitle(AniL10n.string(forKey: "subject_collection_page_title", fallback: "Collections"))
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button(action: onOpenProfileMenu) {
                    Image(systemName: container.sessionManager.isSignedIn ? "person.crop.circle.fill" : "person.crop.circle")
                }
            }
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
                        selectedType = type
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
        } else if subjects.isEmpty {
            ContentUnavailableView("No Anime", systemImage: "tray")
        } else {
            List(subjects, id: \.id) { subject in
                let watched = subject.episodes.filter { $0.collectionType == .done }.count
                let total = max(subject.episodes.count, 1)
                let nextEp = subject.episodes.first { $0.collectionType != .done } ?? subject.episodes.last

                HStack(spacing: 12) {
                    AniAsyncImage(urlString: subject.imageLarge, blurNSFW: subject.nsfw)
                        .frame(width: 60, height: 86)
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                        .onTapGesture {
                            onOpenSubject(Int(subject.id))
                        }

                    VStack(alignment: .leading, spacing: 6) {
                        Text(subject.nameCn.isEmpty ? subject.name : subject.nameCn)
                            .font(.headline)
                            .lineLimit(2)
                            .onTapGesture {
                                onOpenSubject(Int(subject.id))
                            }

                        ProgressView(value: Double(watched), total: Double(total))
                        Text("Watched \(watched) / \(subject.episodes.count)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Spacer()

                    if let nextEp {
                        Button {
                            onOpenEpisode(Int(subject.id), Int(nextEp.episodeId))
                        } label: {
                            Label("Ep.\(nextEp.sort)", systemImage: "play.fill")
                                .font(.caption.bold())
                        }
                        .buttonStyle(.borderedProminent)
                    }
                }
                .padding(.vertical, 4)
            }
            .refreshable {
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
        errorMessage = nil
        defer { isLoading = false }
        do {
            async let statsTask = container.api.subjects.getSubjectCollectionStats()
            async let listTask = container.api.subjects.getSubjectCollections(offset: 0, limit: 50, type: selectedType)
            let (s, l) = try await (statsTask, listTask)
            stats = s
            subjects = l.items
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
