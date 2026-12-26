import AniAPI
import AniCore
import AniDesignSystem
import AniDomain
import SwiftUI

public enum CommentThreadTarget: Hashable, Sendable {
    case episode(subjectId: Int, episodeId: Int)
    case person(personId: Int)
    case character(characterId: Int)
}

/// Reusable BBCode formatting composer sheet for posting comments and replies.
public struct BBCodeCommentComposerSheet: View {
    public let title: String
    public let onSubmit: (String) async throws -> Void
    public let onCancel: () -> Void

    @State private var draft = ""
    @State private var isSubmitting = false
    @State private var errorMessage: String?

    public init(
        title: String,
        onSubmit: @escaping (String) async throws -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.title = title
        self.onSubmit = onSubmit
        self.onCancel = onCancel
    }

    public var body: some View {
        NavigationStack {
            VStack(spacing: 0) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        formatButton("B", tag: "b")
                        formatButton("I", tag: "i")
                        formatButton("S", tag: "s")
                        formatButton("Spoiler", tag: "mask")
                        formatButton("Quote", tag: "quote")
                        formatButton("Code", tag: "code")
                        formatButton("URL", tag: "url")
                    }
                    .padding(.horizontal)
                    .padding(.vertical, 8)
                }
                Divider()

                TextEditor(text: $draft)
                    .padding(12)
                    .frame(minHeight: 160)

                if let errorMessage {
                    Text(errorMessage)
                        .font(.caption)
                        .foregroundStyle(.red)
                        .padding(.horizontal)
                }
                Spacer()
            }
            .navigationTitle(title)
            #if os(iOS)
            .navigationBarTitleDisplayMode(.inline)
            #endif
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Post") {
                        Task { await submit() }
                    }
                    .disabled(isSubmitting || draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    private func formatButton(_ label: String, tag: String) -> some View {
        Button(label) {
            draft += "[\(tag)][/\(tag)]"
        }
        .font(.caption.bold())
        .buttonStyle(.bordered)
    }

    private func submit() async {
        isSubmitting = true
        errorMessage = nil
        defer { isSubmitting = false }
        do {
            try await onSubmit(draft.trimmingCharacters(in: .whitespacesAndNewlines))
            onCancel()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// Episode comments list with voting, deletion, BBCode rendering, and reply thread navigation.
public struct EpisodeCommentsView: View {
    private let episodeID: Int
    private let container: AppContainer
    private let onOpenThread: (_ commentID: String) -> Void

    @State private var comments: [AniEpisodeComment] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var showComposer = false

    public init(
        episodeID: Int,
        container: AppContainer,
        onOpenThread: @escaping (_ commentID: String) -> Void = { _ in }
    ) {
        self.episodeID = episodeID
        self.container = container
        self.onOpenThread = onOpenThread
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("Comments (\(comments.count))")
                    .font(.headline)
                Spacer()
                Button {
                    showComposer = true
                } label: {
                    Label("Write", systemImage: "square.and.pencil")
                        .font(.subheadline)
                }
                .buttonStyle(.bordered)
            }

            if isLoading && comments.isEmpty {
                ProgressView()
                    .frame(maxWidth: .infinity, minHeight: 120)
            } else if let errorMessage, comments.isEmpty {
                LoadErrorCardView(message: errorMessage) {
                    Task { await load() }
                }
            } else if comments.isEmpty {
                ContentUnavailableView("No Comments Yet", systemImage: "bubble.left")
            } else {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(comments, id: \.id) { comment in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                AniAsyncImage(urlString: comment.author?.avatarUrl)
                                    .frame(width: 28, height: 28)
                                    .clipShape(Circle())
                                Text(comment.author?.nickname ?? "User")
                                    .font(.subheadline.bold())
                                Spacer()
                                Label("\(comment.likeCount)", systemImage: "hand.thumbsup")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            RichTextView(bbcode: comment.contentBbcode)

                            HStack(spacing: 16) {
                                Button {
                                    onOpenThread(comment.id)
                                } label: {
                                    Label("\(comment.replyCount) replies", systemImage: "bubble.right")
                                        .font(.caption)
                                }
                                if comment.canDelete {
                                    Button(role: .destructive) {
                                        Task { await deleteComment(comment.id) }
                                    } label: {
                                        Label("Delete", systemImage: "trash")
                                            .font(.caption)
                                    }
                                }
                            }
                            .foregroundStyle(.secondary)
                        }
                        .padding(12)
                        .background(Color.secondary.opacity(0.08), in: RoundedRectangle(cornerRadius: 12))
                    }
                }
            }
        }
        .sheet(isPresented: $showComposer) {
            BBCodeCommentComposerSheet(
                title: "New Comment",
                onSubmit: { text in
                    _ = try await container.api.episodes.createEpisodeComment(
                        episodeId: Int64(episodeID),
                        aniCreateEpisodeCommentRequest: AniCreateEpisodeCommentRequest(contentBbcode: text)
                    )
                    await load()
                },
                onCancel: { showComposer = false }
            )
        }
        .task(id: episodeID) {
            await load()
        }
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let response = try await container.api.episodes.listEpisodeComments(
                episodeId: Int64(episodeID),
                offset: 0,
                limit: 30,
                includeBangumi: true
            )
            comments = response.items
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func deleteComment(_ id: String) async {
        _ = try? await container.api.episodes.deleteEpisodeComment(episodeId: Int64(episodeID), commentId: id)
        await load()
    }
}

/// Standalone comment thread screen (`NavRoutes.CommentThread`).
public struct CommentThreadView: View {
    private let target: CommentThreadTarget
    private let commentID: String
    private let focusReplyID: String?
    private let container: AppContainer

    @State private var rootComment: AniEpisodeComment?
    @State private var replies: [AniEpisodeCommentReply] = []
    @State private var isLoading = true
    @State private var errorMessage: String?
    @State private var showReplyComposer = false

    public init(
        target: CommentThreadTarget,
        commentID: String,
        focusReplyID: String? = nil,
        container: AppContainer
    ) {
        self.target = target
        self.commentID = commentID
        self.focusReplyID = focusReplyID
        self.container = container
    }

    public var body: some View {
        List {
            if let rootComment {
                Section("Original Comment") {
                    VStack(alignment: .leading, spacing: 8) {
                        Text(rootComment.author?.nickname ?? "User")
                            .font(.headline)
                        RichTextView(bbcode: rootComment.contentBbcode)
                    }
                }
            }

            Section("Replies (\(replies.count))") {
                ForEach(replies, id: \.id) { reply in
                    VStack(alignment: .leading, spacing: 6) {
                        Text(reply.author?.nickname ?? "User")
                            .font(.subheadline.bold())
                        RichTextView(bbcode: reply.contentBbcode)
                    }
                    .listRowBackground(
                        reply.id == focusReplyID ? Color.accentColor.opacity(0.12) : nil
                    )
                }
            }
        }
        .overlay {
            if isLoading && rootComment == nil {
                ProgressView()
            } else if let errorMessage, rootComment == nil {
                LoadErrorCardView(message: errorMessage) { Task { await load() } }
            }
        }
        .navigationTitle("Thread")
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button {
                    showReplyComposer = true
                } label: {
                    Label("Reply", systemImage: "arrowshape.turn.up.left")
                }
            }
        }
        .sheet(isPresented: $showReplyComposer) {
            BBCodeCommentComposerSheet(
                title: "Reply",
                onSubmit: { text in
                    if case .episode(_, let episodeID) = target {
                        _ = try await container.api.episodes.createEpisodeReply(
                            episodeId: Int64(episodeID),
                            commentId: commentID,
                            aniCreateEpisodeReplyRequest: AniCreateEpisodeReplyRequest(contentBbcode: text)
                        )
                        await load()
                    }
                },
                onCancel: { showReplyComposer = false }
            )
        }
        .task(id: commentID) {
            await load()
        }
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        guard case .episode(_, let episodeID) = target else { return }
        do {
            async let rootTask = container.api.episodes.getEpisodeComment(episodeId: Int64(episodeID), commentId: commentID)
            async let repliesTask = container.api.episodes.listEpisodeCommentReplies(episodeId: Int64(episodeID), commentId: commentID, limit: 50)
            rootComment = try await rootTask
            replies = (try? await repliesTask)?.items ?? []
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

/// 1–10 subject rating & review editor sheet.
public struct EditRatingSheetView: View {
    private let subjectID: Int
    private let container: AppContainer
    private let onSaved: () -> Void
    private let onCancel: () -> Void

    @State private var score: Int
    @State private var comment: String
    @State private var isPrivate: Bool
    @State private var isSaving = false

    public init(
        subjectID: Int,
        initialScore: Int = 8,
        initialComment: String = "",
        initialPrivate: Bool = false,
        container: AppContainer,
        onSaved: @escaping () -> Void,
        onCancel: @escaping () -> Void
    ) {
        self.subjectID = subjectID
        self.container = container
        self.onSaved = onSaved
        self.onCancel = onCancel
        self._score = State(initialValue: max(1, min(initialScore, 10)))
        self._comment = State(initialValue: initialComment)
        self._isPrivate = State(initialValue: initialPrivate)
    }

    public var body: some View {
        NavigationStack {
            Form {
                Section("Score") {
                    Stepper("Rating: \(score) / 10", value: $score, in: 1...10)
                }
                Section("Review") {
                    TextEditor(text: $comment)
                        .frame(minHeight: 120)
                }
                Section {
                    Toggle("Private", isOn: $isPrivate)
                }
            }
            .navigationTitle("Rate Anime")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        Task { await save() }
                    }
                    .disabled(isSaving)
                }
            }
        }
    }

    private func save() async {
        isSaving = true
        defer { isSaving = false }
        let rating = AniSelfRatingInfo(
            score: score,
            tags: [],
            isPrivate: isPrivate,
            comment: comment.isEmpty ? nil : comment
        )
        _ = try? await container.api.subjects.updateSubjectCollection(
            subjectId: Int64(subjectID),
            aniUpdateSubjectCollectionRequest: AniUpdateSubjectCollectionRequest(collectionType: nil, selfRating: rating)
        )
        onSaved()
    }
}
