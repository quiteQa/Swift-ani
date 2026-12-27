import AniAPI
import AniCore
import AniDesignSystem
import AniDomain
import FeatureComment
import SwiftUI

/// Adaptive Subject Details screen displaying hero banner, collection editor,
/// episode grid, rating histogram, synopsis, tags, characters, staff, relations, and reviews.
public struct SubjectDetailsView: View {
    private let subjectID: Int
    private let container: AppContainer
    private let onOpenEpisode: (_ subjectID: Int, _ episodeID: Int) -> Void
    private let onOpenSubject: (Int) -> Void
    private let onOpenPerson: (Int) -> Void
    private let onOpenCharacter: (Int) -> Void
    private let onOpenRelationGraph: (Int) -> Void
    private let onSearchTag: (String) -> Void

    @State private var subject: AniSubjectCollection?
    @State private var characters: [AniRelatedCharacter] = []
    @State private var staff: [AniRelatedPerson] = []
    @State private var related: [AniRelatedSubject] = []
    @State private var recommendations: [AniSubjectRecommendation] = []
    @State private var reviews: [AniSubjectReview] = []
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var previewImageURL: URL?
    @State private var showRatingSheet = false
    @State private var showOtherEpisodes = false
    @State private var isSummaryExpanded = false

    private let episodeColumns = [
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
        GridItem(.flexible(), spacing: 8),
    ]

    public init(
        subjectID: Int,
        container: AppContainer,
        onOpenEpisode: @escaping (_ subjectID: Int, _ episodeID: Int) -> Void,
        onOpenSubject: @escaping (Int) -> Void,
        onOpenPerson: @escaping (Int) -> Void,
        onOpenCharacter: @escaping (Int) -> Void,
        onOpenRelationGraph: @escaping (Int) -> Void,
        onSearchTag: @escaping (String) -> Void
    ) {
        self.subjectID = subjectID
        self.container = container
        self.onOpenEpisode = onOpenEpisode
        self.onOpenSubject = onOpenSubject
        self.onOpenPerson = onOpenPerson
        self.onOpenCharacter = onOpenCharacter
        self.onOpenRelationGraph = onOpenRelationGraph
        self.onSearchTag = onSearchTag
    }

    public var body: some View {
        GeometryReader { proxy in
            ScrollView {
                if isLoading && subject == nil {
                    ProgressView()
                        .frame(maxWidth: .infinity, minHeight: 300)
                } else if let errorMessage, subject == nil {
                    LoadErrorCardView(message: errorMessage) {
                        Task { await load() }
                    }
                    .padding(.top, 48)
                } else if let subject {
                    if proxy.size.width >= 840 {
                        HStack(alignment: .top, spacing: 28) {
                            VStack(alignment: .leading, spacing: 20) {
                                heroHeader(subject)
                                ratingHistogramSection(subject)
                                synopsisAndTagsSection(subject)
                            }
                            .frame(width: min(380, proxy.size.width * 0.36), alignment: .topLeading)

                            VStack(alignment: .leading, spacing: 24) {
                                episodesSection(subject)
                                if !characters.isEmpty { charactersSection }
                                if !staff.isEmpty { staffSection }
                                if !related.isEmpty { relatedSection }
                                if !recommendations.isEmpty { recommendationsSection }
                                if !reviews.isEmpty { reviewsSection }
                            }
                            .frame(maxWidth: .infinity, alignment: .topLeading)
                        }
                        .padding()
                        .frame(maxWidth: AniDesignTokens.maxWideContentWidth)
                        .frame(maxWidth: .infinity)
                    } else {
                        VStack(alignment: .leading, spacing: 24) {
                            heroHeader(subject)
                            episodesSection(subject)
                            ratingHistogramSection(subject)
                            synopsisAndTagsSection(subject)
                            if !characters.isEmpty { charactersSection }
                            if !staff.isEmpty { staffSection }
                            if !related.isEmpty { relatedSection }
                            if !recommendations.isEmpty { recommendationsSection }
                            if !reviews.isEmpty { reviewsSection }
                        }
                        .padding()
                        .frame(maxWidth: AniDesignTokens.maxWideContentWidth)
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .navigationTitle(
            subject.map { preferredTitle(name: $0.name, nameCn: $0.nameCn) }
                ?? AniL10n.string(forKey: "subject_details_tab_details", fallback: "详情")
        )
        #if os(iOS)
        .navigationBarTitleDisplayMode(.inline)
        #endif
        .sheet(isPresented: $showRatingSheet) {
            if let subject {
                EditRatingSheetView(
                    subjectID: subjectID,
                    initialScore: subject.selfRating.score > 0 ? subject.selfRating.score : 8,
                    initialComment: subject.selfRating.comment ?? "",
                    initialPrivate: subject.selfRating.isPrivate,
                    container: container,
                    onSaved: {
                        showRatingSheet = false
                        Task { await load() }
                    },
                    onCancel: {
                        showRatingSheet = false
                    }
                )
                .presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible)
            }
        }
        .sheet(item: Binding(
            get: { previewImageURL.map { IdentifiableURL(url: $0) } },
            set: { previewImageURL = $0?.url }
        )) { item in
            AniImageViewer(url: item.url) {
                previewImageURL = nil
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .refreshable {
            await load()
        }
        .task(id: subjectID) {
            await load()
        }
    }

    private func preferredTitle(name: String, nameCn: String) -> String {
        if container.appSettingsState.snapshot.ui.useOriginalTitle {
            return name.isEmpty ? nameCn : name
        }
        return nameCn.isEmpty ? name : nameCn
    }

    private func secondaryTitle(name: String, nameCn: String) -> String? {
        if container.appSettingsState.snapshot.ui.useOriginalTitle {
            guard !nameCn.isEmpty, nameCn != name else { return nil }
            return nameCn
        }
        guard !name.isEmpty, name != nameCn else { return nil }
        return name
    }

    private func shouldBlurNSFW(_ isNSFW: Bool) -> Bool {
        guard isNSFW else { return false }
        return container.appSettingsState.snapshot.ui.nsfwMode != .display
    }

    private func heroHeader(_ subject: AniSubjectCollection) -> some View {
        let mainCount = subject.episodes.filter { $0.type == .main }.count
        let totalCount = mainCount > 0 ? mainCount : subject.episodes.count
        let firstPlayable = subject.episodes.first(where: { $0.type == .main && $0.collectionType != .done })
            ?? subject.episodes.first(where: { $0.type == .main })
            ?? subject.episodes.first
        let blurCover = shouldBlurNSFW(subject.nsfw)

        return VStack(alignment: .leading, spacing: 16) {
            ZStack(alignment: .bottomLeading) {
                AniAsyncImage(urlString: subject.imageLarge, contentMode: .fill, blurNSFW: blurCover)
                    .frame(height: 184)
                    .frame(maxWidth: .infinity)
                    .clipped()
                    .blur(radius: 28)
                    .opacity(0.28)
                    .mask(
                        LinearGradient(
                            colors: [.black, .black.opacity(0.5), .clear],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))

                HStack(alignment: .top, spacing: 14) {
                    Color.secondary.opacity(0.15)
                        .frame(width: 108, height: 156)
                        .overlay {
                            AniAsyncImage(urlString: subject.imageLarge, contentMode: .fill, blurNSFW: blurCover)
                        }
                        .clipped()
                        .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .stroke(Color.white.opacity(0.16), lineWidth: 0.75)
                        )
                        .shadow(color: .black.opacity(0.28), radius: 10, y: 5)
                        .onTapGesture {
                            previewImageURL = URL(string: subject.imageLarge)
                        }

                    VStack(alignment: .leading, spacing: 7) {
                        Text(preferredTitle(name: subject.name, nameCn: subject.nameCn))
                            .font(.title3.bold())
                            .lineLimit(3)
                            .fixedSize(horizontal: false, vertical: true)

                        if let subtitle = secondaryTitle(name: subject.name, nameCn: subject.nameCn) {
                            Text(subtitle)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(2)
                        }

                        HStack(spacing: 8) {
                            if let score = subject.score, !score.isEmpty {
                                HStack(spacing: 4) {
                                    Image(systemName: "star.fill")
                                        .font(.caption2)
                                        .foregroundStyle(.orange)
                                    Text(score)
                                        .font(.subheadline.bold().monospacedDigit())
                                        .foregroundStyle(.orange)
                                }
                                .padding(.horizontal, 8)
                                .padding(.vertical, 3)
                                .background(Color.orange.opacity(0.14), in: Capsule())
                            }
                            if let rank = subject.rank, rank > 0 {
                                Text("#\(rank)")
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 8)
                                    .padding(.vertical, 3)
                                    .background(Color.secondary.opacity(0.14), in: Capsule())
                            }
                        }

                        HStack(spacing: 8) {
                            if !subject.airDate.isEmpty {
                                Label(subject.airDate, systemImage: "calendar")
                            }
                            if totalCount > 0 {
                                Text("· \(totalCount) 话")
                            }
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 2)
                }
                .padding(12)
            }

            // Full-width action bar below cover so labels never wrap or clip
            HStack(spacing: 10) {
                if let firstPlayable {
                    Button {
                        onOpenEpisode(subjectID, Int(firstPlayable.episodeId))
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "play.fill")
                            Text("\(AniL10n.string(forKey: "cache_management_play", fallback: "观看")) 第 \(firstPlayable.sort) 话")
                                .lineLimit(1)
                                .minimumScaleFactor(0.85)
                        }
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity)
                        .frame(height: 44)
                        .background(Color.accentColor, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                }

                Menu {
                    ForEach(AniCollectionType.allCases, id: \.self) { type in
                        Button(type.displayTitle) {
                            Task { await updateCollectionType(type) }
                        }
                    }
                    if subject.collectionType != nil {
                        Divider()
                        Button(AniL10n.string(forKey: "subject_collection_delete_action", fallback: "取消追番"), role: .destructive) {
                            Task { await deleteCollection() }
                        }
                    }
                } label: {
                    HStack(spacing: 5) {
                        Image(systemName: subject.collectionType == nil ? "plus" : "checkmark")
                        Text(subject.collectionType?.displayTitle ?? AniL10n.string(forKey: "subject_collection_collect", fallback: "追番"))
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 14)
                    .frame(minWidth: 92, minHeight: 44)
                    .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)

                Button {
                    showRatingSheet = true
                } label: {
                    let scoreText = subject.selfRating.score > 0
                        ? "\(subject.selfRating.score)"
                        : AniL10n.string(forKey: "subject_details_rate", fallback: "评分")
                    HStack(spacing: 4) {
                        Image(systemName: subject.selfRating.score > 0 ? "star.fill" : "star")
                            .foregroundStyle(subject.selfRating.score > 0 ? .orange : .primary)
                        Text(scoreText)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                    }
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.primary)
                    .padding(.horizontal, 12)
                    .frame(minWidth: 76, minHeight: 44)
                    .background(Color.secondary.opacity(0.14), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func episodesSection(_ subject: AniSubjectCollection) -> some View {
        let mainEpisodes = subject.episodes.filter { $0.type == .main }
        let otherEpisodes = subject.episodes.filter { $0.type != .main }
        let displayed = (showOtherEpisodes && !otherEpisodes.isEmpty)
            ? otherEpisodes
            : (mainEpisodes.isEmpty ? subject.episodes : mainEpisodes)

        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("\(AniL10n.string(forKey: "subject_details_episodes", fallback: "选集")) (\(displayed.count))")
                    .font(.headline)
                Spacer()
                if !mainEpisodes.isEmpty && !otherEpisodes.isEmpty {
                    HStack(spacing: 4) {
                        episodeFilterPill(
                            title: "\(AniL10n.string(forKey: "subject_details_main_episodes", fallback: "正片")) \(mainEpisodes.count)",
                            selected: !showOtherEpisodes
                        ) {
                            showOtherEpisodes = false
                        }
                        episodeFilterPill(
                            title: "\(AniL10n.string(forKey: "subject_details_other_episodes", fallback: "其他")) \(otherEpisodes.count)",
                            selected: showOtherEpisodes
                        ) {
                            showOtherEpisodes = true
                        }
                    }
                }
            }

            LazyVGrid(columns: episodeColumns, spacing: 8) {
                ForEach(Array(displayed.enumerated()), id: \.element.episodeId) { index, ep in
                    let watched = ep.collectionType == .done
                    let subtitle = ep.nameCn.isEmpty ? ep.name : ep.nameCn
                    let label = ep.type == .main ? ep.sort : "\(ep.type.rawValue) \(ep.sort)"
                    let idsUpToCurrent = displayed.prefix(index + 1).map(\.episodeId)
                    Button {
                        onOpenEpisode(subjectID, Int(ep.episodeId))
                    } label: {
                        VStack(spacing: 3) {
                            HStack(spacing: 3) {
                                Text(label)
                                    .font(.subheadline.weight(.semibold).monospacedDigit())
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.8)
                                if watched {
                                    Image(systemName: "checkmark.circle.fill")
                                        .font(.system(size: 10))
                                        .foregroundStyle(Color.accentColor)
                                }
                            }
                            if !subtitle.isEmpty {
                                Text(subtitle)
                                    .font(.system(size: 10))
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .frame(height: 52)
                        .padding(.horizontal, 6)
                        .background(
                            watched ? Color.accentColor.opacity(0.18) : Color.secondary.opacity(0.10),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 10, style: .continuous)
                                .stroke(watched ? Color.accentColor.opacity(0.45) : Color.primary.opacity(0.06), lineWidth: 0.75)
                        )
                        .foregroundStyle(watched ? Color.accentColor : .primary)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(watched ? "标记为未看" : "标记为看过") {
                            Task { await toggleEpisodeWatched(ep) }
                        }
                        Button("标记至此话全部看过") {
                            Task { await batchMarkWatched(episodeIds: idsUpToCurrent) }
                        }
                    }
                }
            }
        }
    }

    private func episodeFilterPill(title: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.caption.weight(.medium))
                .padding(.horizontal, 10)
                .padding(.vertical, 5)
                .background(
                    selected ? Color.accentColor.opacity(0.2) : Color.secondary.opacity(0.12),
                    in: Capsule()
                )
                .foregroundStyle(selected ? Color.accentColor : .secondary)
        }
        .buttonStyle(.plain)
    }

    private func ratingHistogramSection(_ subject: AniSubjectCollection) -> some View {
        let totalVotes = subject.scoreDetails.values.reduce(0, +)
        let maxCount = max(subject.scoreDetails.values.max() ?? 1, 1)
        return VStack(alignment: .leading, spacing: 10) {
            Text(AniL10n.string(forKey: "subject_details_rating", fallback: "评分"))
                .font(.headline)

            HStack(alignment: .bottom, spacing: 16) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(subject.score ?? "--")
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .foregroundStyle(.orange)
                    if totalVotes > 0 {
                        Text("\(totalVotes) 人评分")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
                .frame(minWidth: 70, alignment: .leading)

                HStack(alignment: .bottom, spacing: 5) {
                    ForEach(1...10, id: \.self) { score in
                        let count = subject.scoreDetails[String(score)] ?? 0
                        let ratio = CGFloat(count) / CGFloat(maxCount)
                        VStack(spacing: 4) {
                            RoundedRectangle(cornerRadius: 3, style: .continuous)
                                .fill(
                                    LinearGradient(
                                        colors: [Color.accentColor, Color.accentColor.opacity(0.55)],
                                        startPoint: .top,
                                        endPoint: .bottom
                                    )
                                )
                                .frame(height: max(3, 56 * ratio))
                            Text("\(score)")
                                .font(.system(size: 9).monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        .frame(maxWidth: .infinity)
                    }
                }
                .frame(height: 76)
            }
            .padding(14)
            .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }

    private func synopsisAndTagsSection(_ subject: AniSubjectCollection) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if !subject.summary.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    Text(AniL10n.string(forKey: "subject_details_summary", fallback: "简介"))
                        .font(.headline)
                    VStack(alignment: .leading, spacing: 8) {
                        Text(subject.summary)
                            .font(.subheadline)
                            .foregroundStyle(.secondary)
                            .lineSpacing(4)
                            .lineLimit(isSummaryExpanded ? nil : 4)
                        if subject.summary.count > 120 {
                            Button {
                                withAnimation(.easeInOut(duration: 0.2)) {
                                    isSummaryExpanded.toggle()
                                }
                            } label: {
                                Text(isSummaryExpanded
                                     ? AniL10n.string(forKey: "subject_details_show_less", fallback: "收起")
                                     : AniL10n.string(forKey: "subject_details_show_more", fallback: "展开"))
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(Color.accentColor)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(14)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                }
            }
            if !subject.tags.isEmpty {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        ForEach(subject.tags.prefix(15), id: \.name) { tag in
                            Button {
                                onSearchTag(tag.name)
                            } label: {
                                TagChipView(label: tag.name, count: tag.count)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
    }

    private var charactersSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(AniL10n.string(forKey: "subject_details_characters", fallback: "角色"))
                .font(.headline)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(characters.prefix(20), id: \.character.id) { item in
                        Button {
                            onOpenCharacter(Int(item.character.id))
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                AniAsyncImage(urlString: item.character.imageMedium)
                                    .frame(width: 72, height: 72)
                                    .clipShape(Circle())
                                Text(item.character.nameCn.isEmpty ? item.character.name : item.character.nameCn)
                                    .font(.caption.weight(.medium))
                                    .lineLimit(1)
                                if let actor = item.character.actors.first {
                                    Text(actor.nameCn.isEmpty ? actor.name : actor.nameCn)
                                        .font(.caption2)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            .frame(width: 80)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var staffSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(AniL10n.string(forKey: "subject_details_staff", fallback: "制作人员"))
                .font(.headline)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(staff.prefix(20), id: \.person.id) { item in
                        Button {
                            onOpenPerson(Int(item.person.id))
                        } label: {
                            VStack(alignment: .leading, spacing: 4) {
                                AniAsyncImage(urlString: item.person.imageMedium)
                                    .frame(width: 64, height: 64)
                                    .clipShape(Circle())
                                Text(item.person.nameCn.isEmpty ? item.person.name : item.person.nameCn)
                                    .font(.caption.weight(.medium))
                                    .lineLimit(1)
                            }
                            .frame(width: 76)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var relatedSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text(AniL10n.string(forKey: "subject_details_related_subjects", fallback: "相关条目"))
                    .font(.headline)
                Spacer()
                Button("关系图") {
                    onOpenRelationGraph(subjectID)
                }
                .font(.subheadline)
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(related, id: \.id) { item in
                        Button {
                            onOpenSubject(Int(item.id))
                        } label: {
                            SubjectCoverCardView(
                                title: preferredTitle(name: item.name, nameCn: item.nameCn),
                                imageURL: item.imageLarge
                            )
                            .frame(width: 112)
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
    }

    private var recommendationsSection: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("猜你喜欢")
                .font(.headline)
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .top, spacing: 12) {
                    ForEach(Array(recommendations.enumerated()), id: \.offset) { _, item in
                        Button {
                            if let targetID = item.subjectId {
                                onOpenSubject(Int(targetID))
                            }
                        } label: {
                            SubjectCoverCardView(
                                title: preferredTitle(name: item.subjectName, nameCn: item.subjectNameCn),
                                subtitle: item.desc1.isEmpty ? nil : item.desc1,
                                imageURL: item.imageUrl
                            )
                            .frame(width: 112)
                        }
                        .buttonStyle(.plain)
                        .disabled(item.subjectId == nil)
                    }
                }
            }
        }
    }

    private var reviewsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(AniL10n.string(forKey: "subject_details_hot_reviews", fallback: "短评"))
                .font(.headline)
            ForEach(reviews.prefix(10), id: \.id) { review in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(review.author?.nickname ?? "用户")
                            .font(.subheadline.bold())
                        Spacer()
                        if review.rating > 0 {
                            Label("\(review.rating)/10", systemImage: "star.fill")
                                .font(.caption)
                                .foregroundStyle(.orange)
                        }
                    }
                    RichTextView(bbcode: review.contentBbcode) { url in
                        previewImageURL = url
                    }
                    HStack {
                        Button {
                            Task { await voteReview(review) }
                        } label: {
                            Label(
                                "\(review.likeCount)",
                                systemImage: review.selfVote == .like ? "hand.thumbsup.fill" : "hand.thumbsup"
                            )
                            .font(.caption)
                            .foregroundStyle(review.selfVote == .like ? Color.accentColor : .secondary)
                        }
                        .buttonStyle(.plain)
                        Spacer()
                    }
                }
                .padding(12)
                .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
            }
        }
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        let id = Int64(subjectID)
        do {
            async let subjectTask = container.api.subjects.getSubject(subjectId: id)
            async let charsTask = container.api.subjects.getSubjectCharacters(subjectId: id, withActors: true)
            async let staffTask = container.api.subjects.getSubjectStaff(subjectId: id)
            async let relatedTask = container.api.subjects.getRelatedSubjects(subjectId: id)
            async let recommendationsTask = container.api.subjects.getSubjectRecommendations(
                subjectId: id,
                userAgent: HTTPUserAgentMode.defaultBrowserUserAgent,
                limit: 12
            )
            async let reviewsTask = container.api.subjects.getSubjectReviews(subjectId: id, offset: 0, limit: 10)

            subject = try await subjectTask
            characters = (try? await charsTask) ?? []
            staff = (try? await staffTask) ?? []
            related = (try? await relatedTask) ?? []
            recommendations = ((try? await recommendationsTask) ?? []).filter { !$0.isAdvertisement }
            reviews = (try? await reviewsTask)?.items ?? []
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func voteReview(_ review: AniSubjectReview) async {
        _ = try? await container.api.subjects.voteSubjectReview(
            subjectId: Int64(subjectID),
            reviewId: review.id,
            vote: .like
        )
        await load()
    }

    private func batchMarkWatched(episodeIds: [Int64]) async {
        guard !episodeIds.isEmpty else { return }
        _ = try? await container.api.subjects.batchUpdateEpisodeCollections(
            subjectId: Int64(subjectID),
            aniBatchUpdateEpisodeCollectionsRequest: AniBatchUpdateEpisodeCollectionsRequest(
                episodeIds: episodeIds,
                episodeCollectionType: .done
            )
        )
        await load()
    }

    private func updateCollectionType(_ type: AniCollectionType) async {
        _ = try? await container.api.subjects.updateSubjectCollection(
            subjectId: Int64(subjectID),
            aniUpdateSubjectCollectionRequest: AniUpdateSubjectCollectionRequest(collectionType: type, selfRating: nil)
        )
        await load()
    }

    private func deleteCollection() async {
        _ = try? await container.api.subjects.deleteSubjectCollection(subjectId: Int64(subjectID))
        await load()
    }

    private func toggleEpisodeWatched(_ ep: AniEpisodeCollection) async {
        let next: AniEpisodeCollectionTypeUpdate = ep.collectionType == .done ? .notCollected : .done
        do {
            _ = try await container.api.subjects.updateEpisodeCollection(
                subjectId: Int64(subjectID),
                episodeId: ep.episodeId,
                aniUpdateEpisodeCollectionRequest: AniUpdateEpisodeCollectionRequest(episodeCollectionType: next)
            )
        } catch {
            // Persist offline pending op when network fails.
            try? await container.episodeCollectionPendingRepository.enqueue(
                subjectID: Int64(subjectID),
                episodeID: ep.episodeId,
                collectionType: next.rawValue
            )
        }
        await load()
    }
}

/// Person (voice actor / staff) details screen (`NavRoutes.PersonDetail`).
public struct PersonDetailsView: View {
    private let personID: Int
    private let container: AppContainer
    private let onOpenSubject: (Int) -> Void

    @State private var details: AniPersonDetails?
    @State private var works: [AniPersonWork] = []
    @State private var casts: [AniPersonCast] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    public init(personID: Int, container: AppContainer, onOpenSubject: @escaping (Int) -> Void) {
        self.personID = personID
        self.container = container
        self.onOpenSubject = onOpenSubject
    }

    public var body: some View {
        ScrollView {
            if isLoading && details == nil {
                ProgressView().frame(maxWidth: .infinity, minHeight: 240)
            } else if let errorMessage, details == nil {
                LoadErrorCardView(message: errorMessage) { Task { await load() } }
            } else if let details {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(alignment: .top, spacing: 14) {
                        AniAsyncImage(urlString: details.person.imageLarge)
                            .frame(width: 96, height: 128)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        VStack(alignment: .leading, spacing: 6) {
                            Text(details.person.nameCn.isEmpty ? details.person.name : details.person.nameCn)
                                .font(.title3.bold())
                            Text(details.career.joined(separator: " · "))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if !details.person.summary.isEmpty {
                        RichTextView(bbcode: details.person.summary)
                    }
                    if !casts.isEmpty {
                        Text("配音角色").font(.headline)
                        ForEach(casts.prefix(20), id: \.subject.id) { cast in
                            Button {
                                onOpenSubject(Int(cast.subject.id))
                            } label: {
                                HStack {
                                    Text(cast.character.nameCn.isEmpty ? cast.character.name : cast.character.nameCn)
                                        .fontWeight(.medium)
                                    Spacer()
                                    Text(cast.subject.nameCn.isEmpty ? cast.subject.name : cast.subject.nameCn)
                                        .foregroundStyle(.secondary)
                                        .lineLimit(1)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    if !works.isEmpty {
                        Text("参与作品").font(.headline)
                        ForEach(works.prefix(20), id: \.subject.id) { work in
                            Button {
                                onOpenSubject(Int(work.subject.id))
                            } label: {
                                HStack {
                                    AniAsyncImage(urlString: work.subject.imageLarge)
                                        .frame(width: 44, height: 62)
                                        .clipShape(RoundedRectangle(cornerRadius: 6))
                                    Text(work.subject.nameCn.isEmpty ? work.subject.name : work.subject.nameCn)
                                    Spacer()
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    EntityCommentsView(target: .person(personId: personID), container: container)
                }
                .padding()
            }
        }
        .navigationTitle(details?.person.nameCn.isEmpty == false ? (details?.person.nameCn ?? "") : "人物详情")
        .task(id: personID) { await load() }
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        let id = Int64(personID)
        do {
            async let d = container.api.persons.getPersonDetails(personId: id)
            async let w = container.api.persons.getPersonWorks(personId: id, offset: 0, limit: 20)
            async let c = container.api.persons.getPersonCasts(personId: id, offset: 0, limit: 20)
            details = try await d
            works = (try? await w)?.items ?? []
            casts = (try? await c)?.items ?? []
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Character details screen (`NavRoutes.CharacterDetail`).
public struct CharacterDetailsView: View {
    private let characterID: Int
    private let container: AppContainer
    private let onOpenSubject: (Int) -> Void

    @State private var details: AniCharacterDetails?
    @State private var subjects: [AniCharacterSubject] = []
    @State private var isLoading = true
    @State private var errorMessage: String?

    public init(characterID: Int, container: AppContainer, onOpenSubject: @escaping (Int) -> Void) {
        self.characterID = characterID
        self.container = container
        self.onOpenSubject = onOpenSubject
    }

    public var body: some View {
        ScrollView {
            if isLoading && details == nil {
                ProgressView().frame(maxWidth: .infinity, minHeight: 240)
            } else if let errorMessage, details == nil {
                LoadErrorCardView(message: errorMessage) { Task { await load() } }
            } else if let details {
                VStack(alignment: .leading, spacing: 20) {
                    HStack(alignment: .top, spacing: 14) {
                        AniAsyncImage(urlString: details.character.imageLarge)
                            .frame(width: 96, height: 128)
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        VStack(alignment: .leading, spacing: 6) {
                            Text(details.character.nameCn.isEmpty ? details.character.name : details.character.nameCn)
                                .font(.title3.bold())
                            Text(details.character.name)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                    if !details.summary.isEmpty {
                        RichTextView(bbcode: details.summary)
                    }
                    if !subjects.isEmpty {
                        Text("出演作品").font(.headline)
                        ForEach(subjects, id: \.subject.id) { item in
                            Button {
                                onOpenSubject(Int(item.subject.id))
                            } label: {
                                HStack(spacing: 12) {
                                    AniAsyncImage(urlString: item.subject.imageLarge)
                                        .frame(width: 44, height: 62)
                                        .clipShape(RoundedRectangle(cornerRadius: 6))
                                    Text(item.subject.nameCn.isEmpty ? item.subject.name : item.subject.nameCn)
                                    Spacer()
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    EntityCommentsView(target: .character(characterId: characterID), container: container)
                }
                .padding()
            }
        }
        .navigationTitle(details?.character.nameCn.isEmpty == false ? (details?.character.nameCn ?? "") : "角色详情")
        .task(id: characterID) { await load() }
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        let id = Int64(characterID)
        do {
            async let d = container.api.characters.getCharacterDetails(characterId: id)
            async let s = container.api.characters.getCharacterSubjects(characterId: id, offset: 0, limit: 20)
            details = try await d
            subjects = (try? await s)?.items ?? []
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Interactive Subject Relation Graph screen (`NavRoutes.SubjectRelationGraph`).
public struct SubjectRelationGraphView: View {
    private let subjectID: Int
    private let container: AppContainer
    private let onOpenSubject: (Int) -> Void

    @State private var graph: AniSubjectRelationGraph?
    @State private var isLoading = true
    @State private var errorMessage: String?

    public init(subjectID: Int, container: AppContainer, onOpenSubject: @escaping (Int) -> Void) {
        self.subjectID = subjectID
        self.container = container
        self.onOpenSubject = onOpenSubject
    }

    public var body: some View {
        ScrollView {
            if isLoading && graph == nil {
                ProgressView().frame(maxWidth: .infinity, minHeight: 240)
            } else if let errorMessage, graph == nil {
                LoadErrorCardView(message: errorMessage) { Task { await load() } }
            } else if let graph {
                let nodesByID = Dictionary(uniqueKeysWithValues: graph.nodes.map { ($0.id, $0) })
                let mainlineSet = Set(graph.mainline)
                let sideNodes = graph.nodes.filter { !mainlineSet.contains($0.id) }

                VStack(alignment: .leading, spacing: 20) {
                    Text("主线系列")
                        .font(.headline)
                    ForEach(Array(graph.mainline.enumerated()), id: \.element) { idx, nodeID in
                        if let node = nodesByID[nodeID] {
                            VStack(spacing: 6) {
                                relationNodeRow(node, isCurrent: Int(node.id) == subjectID)
                                if idx < graph.mainline.count - 1 {
                                    Image(systemName: "arrow.down")
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                }
                            }
                        }
                    }

                    if !sideNodes.isEmpty {
                        Text("番外与衍生")
                            .font(.headline)
                        ForEach(sideNodes, id: \.id) { node in
                            relationNodeRow(node, isCurrent: Int(node.id) == subjectID)
                        }
                    }
                }
                .padding()
            }
        }
        .navigationTitle("关系图")
        .task(id: subjectID) { await load() }
    }

    private func relationNodeRow(_ node: AniSubjectRelationGraphNode, isCurrent: Bool) -> some View {
        Button {
            if !isCurrent { onOpenSubject(Int(node.id)) }
        } label: {
            HStack(spacing: 12) {
                AniAsyncImage(urlString: node.imageLarge)
                    .frame(width: 48, height: 68)
                    .clipShape(RoundedRectangle(cornerRadius: 8))
                VStack(alignment: .leading, spacing: 4) {
                    Text(node.nameCn.isEmpty ? node.name : node.nameCn)
                        .font(.subheadline.weight(.semibold))
                    HStack(spacing: 8) {
                        Text(node.airDate)
                        Text("\(node.episodeCount) 话")
                        if let collection = node.collectionType {
                            Text(collection.displayTitle)
                                .foregroundStyle(Color.accentColor)
                        }
                    }
                    .font(.caption)
                    .foregroundStyle(.secondary)
                }
                Spacer()
                if isCurrent {
                    Text("当前")
                        .font(.caption.bold())
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Color.accentColor.opacity(0.2), in: Capsule())
                }
            }
            .padding(10)
            .background(
                isCurrent ? Color.accentColor.opacity(0.1) : Color.secondary.opacity(0.08),
                in: RoundedRectangle(cornerRadius: 12)
            )
        }
        .buttonStyle(.plain)
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            graph = try await container.api.subjects.getSubjectRelationGraph(subjectId: Int64(subjectID))
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

private struct IdentifiableURL: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}
