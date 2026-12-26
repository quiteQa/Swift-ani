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
    @State private var reviews: [AniSubjectReview] = []
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var previewImageURL: URL?
    @State private var showRatingSheet = false

    private let episodeColumns = [
        GridItem(.adaptive(minimum: 72, maximum: 96), spacing: 8),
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
                            if !reviews.isEmpty { reviewsSection }
                        }
                        .padding()
                        .frame(maxWidth: AniDesignTokens.maxWideContentWidth)
                        .frame(maxWidth: .infinity)
                    }
                }
            }
        }
        .navigationTitle(subject?.nameCn.isEmpty == false ? (subject?.nameCn ?? "") : (subject?.name ?? AniL10n.string(forKey: "subject_details_tab_details", fallback: "Details")))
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
            }
        }
        .sheet(item: Binding(
            get: { previewImageURL.map { IdentifiableURL(url: $0) } },
            set: { previewImageURL = $0?.url }
        )) { item in
            AniImageViewer(url: item.url) {
                previewImageURL = nil
            }
        }
        .refreshable {
            await load()
        }
        .task(id: subjectID) {
            await load()
        }
    }

    private func heroHeader(_ subject: AniSubjectCollection) -> some View {
        HStack(alignment: .top, spacing: 16) {
            AniAsyncImage(urlString: subject.imageLarge, blurNSFW: subject.nsfw)
                .frame(width: 118, height: 168)
                .clipShape(RoundedRectangle(cornerRadius: 12))
                .onTapGesture {
                    previewImageURL = URL(string: subject.imageLarge)
                }

            VStack(alignment: .leading, spacing: 8) {
                Text(subject.nameCn.isEmpty ? subject.name : subject.nameCn)
                    .font(.title3.bold())
                if !subject.name.isEmpty && subject.name != subject.nameCn {
                    Text(subject.name)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

                HStack(spacing: 12) {
                    if let score = subject.score {
                        Label(score, systemImage: "star.fill")
                            .font(.subheadline.bold())
                            .foregroundStyle(.orange)
                    }
                    if let rank = subject.rank, rank > 0 {
                        Text("Rank #\(rank)")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }

                Text(subject.airDate)
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    Menu {
                        ForEach(AniCollectionType.allCases, id: \.self) { type in
                            Button(type.displayTitle) {
                                Task { await updateCollectionType(type) }
                            }
                        }
                        if subject.collectionType != nil {
                            Divider()
                            Button("Remove Collection", role: .destructive) {
                                Task { await deleteCollection() }
                            }
                        }
                    } label: {
                        Label(
                            subject.collectionType?.displayTitle ?? AniL10n.string(forKey: "subject_collection_collect", fallback: "Collect"),
                            systemImage: subject.collectionType == nil ? "plus" : "checkmark"
                        )
                        .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.borderedProminent)

                    if let firstPlayable = subject.episodes.first(where: { $0.collectionType != .done }) ?? subject.episodes.first {
                        Button {
                            onOpenEpisode(subjectID, Int(firstPlayable.episodeId))
                        } label: {
                            Label(AniL10n.string(forKey: "cache_management_play", fallback: "Watch"), systemImage: "play.fill")
                                .font(.subheadline.weight(.semibold))
                        }
                        .buttonStyle(.bordered)
                    }

                    Button {
                        showRatingSheet = true
                    } label: {
                        let scoreText = subject.selfRating.score > 0
                            ? "\(subject.selfRating.score)"
                            : AniL10n.string(forKey: "subject_details_rate", fallback: "Rate")
                        Label(scoreText, systemImage: subject.selfRating.score > 0 ? "star.fill" : "star")
                            .font(.subheadline.weight(.semibold))
                    }
                    .buttonStyle(.bordered)
                }
            }
        }
    }

    private func episodesSection(_ subject: AniSubjectCollection) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("\(AniL10n.string(forKey: "subject_details_episodes", fallback: "Episodes")) (\(subject.episodes.count))")
                    .font(.headline)
                Spacer()
            }
            LazyVGrid(columns: episodeColumns, spacing: 8) {
                ForEach(subject.episodes, id: \.episodeId) { ep in
                    let watched = ep.collectionType == .done
                    Button {
                        onOpenEpisode(subjectID, Int(ep.episodeId))
                    } label: {
                        VStack(spacing: 2) {
                            Text(ep.sort)
                                .font(.subheadline.weight(.semibold))
                            if !ep.nameCn.isEmpty {
                                Text(ep.nameCn)
                                    .font(.caption2)
                                    .lineLimit(1)
                            }
                        }
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 8)
                        .padding(.horizontal, 4)
                        .background(
                            watched ? Color.accentColor.opacity(0.22) : Color.secondary.opacity(0.12),
                            in: RoundedRectangle(cornerRadius: 8)
                        )
                        .foregroundStyle(watched ? Color.accentColor : .primary)
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(watched ? "Mark Unwatched" : "Mark Watched") {
                            Task { await toggleEpisodeWatched(ep) }
                        }
                    }
                }
            }
        }
    }

    private func ratingHistogramSection(_ subject: AniSubjectCollection) -> some View {
        let maxCount = max(subject.scoreDetails.values.max() ?? 1, 1)
        return VStack(alignment: .leading, spacing: 8) {
            Text(AniL10n.string(forKey: "subject_details_rating", fallback: "Ratings"))
                .font(.headline)
            HStack(alignment: .bottom, spacing: 6) {
                ForEach(1...10, id: \.self) { score in
                    let count = subject.scoreDetails[String(score)] ?? 0
                    let ratio = CGFloat(count) / CGFloat(maxCount)
                    VStack(spacing: 4) {
                        RoundedRectangle(cornerRadius: 3)
                            .fill(Color.accentColor.opacity(0.75))
                            .frame(height: max(4, 60 * ratio))
                        Text("\(score)")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 82)
        }
    }

    private func synopsisAndTagsSection(_ subject: AniSubjectCollection) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if !subject.summary.isEmpty {
                Text(AniL10n.string(forKey: "subject_details_summary", fallback: "Synopsis"))
                    .font(.headline)
                Text(subject.summary)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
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
            Text(AniL10n.string(forKey: "subject_details_characters", fallback: "Characters"))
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
            Text(AniL10n.string(forKey: "subject_details_staff", fallback: "Staff"))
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
                Text(AniL10n.string(forKey: "subject_details_related_subjects", fallback: "Related"))
                    .font(.headline)
                Spacer()
                Button("Relation Graph") {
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
                                title: item.nameCn.isEmpty ? item.name : item.nameCn,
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

    private var reviewsSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(AniL10n.string(forKey: "subject_details_hot_reviews", fallback: "Reviews"))
                .font(.headline)
            ForEach(reviews.prefix(10), id: \.id) { review in
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text(review.author?.nickname ?? "User")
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
            async let reviewsTask = container.api.subjects.getSubjectReviews(subjectId: id, offset: 0, limit: 10)

            subject = try await subjectTask
            characters = (try? await charsTask) ?? []
            staff = (try? await staffTask) ?? []
            related = (try? await relatedTask) ?? []
            reviews = (try? await reviewsTask)?.items ?? []
        } catch {
            errorMessage = error.localizedDescription
        }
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
                        Text("Voice Roles").font(.headline)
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
                        Text("Works").font(.headline)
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
                }
                .padding()
            }
        }
        .navigationTitle(details?.person.nameCn.isEmpty == false ? (details?.person.nameCn ?? "") : "Person")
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
                        Text("Appearances").font(.headline)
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
                }
                .padding()
            }
        }
        .navigationTitle(details?.character.nameCn.isEmpty == false ? (details?.character.nameCn ?? "") : "Character")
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
                    Text("Mainline Series")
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
                        Text("Side Stories & Related")
                            .font(.headline)
                        ForEach(sideNodes, id: \.id) { node in
                            relationNodeRow(node, isCurrent: Int(node.id) == subjectID)
                        }
                    }
                }
                .padding()
            }
        }
        .navigationTitle("Relation Graph")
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
                        Text("\(node.episodeCount) eps")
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
                    Text("Current")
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
