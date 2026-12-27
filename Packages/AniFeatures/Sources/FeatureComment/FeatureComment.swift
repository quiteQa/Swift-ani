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

public enum EntityCommentTarget: Hashable, Sendable {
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
                        formatButton("粗体", tag: "b")
                        formatButton("斜体", tag: "i")
                        formatButton("删除线", tag: "s")
                        formatButton("剧透", tag: "mask")
                        formatButton("引用", tag: "quote")
                        formatButton("代码", tag: "code")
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
                    Button("取消", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("发布") {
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
    @State private var reportFeedback: String?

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
                Text("评论（\(comments.count)）")
                    .font(.headline)
                Spacer()
                Button {
                    showComposer = true
                } label: {
                    Label("写评论", systemImage: "square.and.pencil")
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
                ContentUnavailableView("暂无评论", systemImage: "bubble.left")
            } else {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(comments, id: \.id) { comment in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                AniAsyncImage(urlString: comment.author?.avatarUrl)
                                    .frame(width: 28, height: 28)
                                    .clipShape(Circle())
                                Text(comment.author?.nickname ?? "用户")
                                    .font(.subheadline.bold())
                                Spacer()
                                Button {
                                    Task { await toggleVote(comment, vote: .like) }
                                } label: {
                                    Label(
                                        "\(comment.likeCount)",
                                        systemImage: comment.selfVote == .like ? "hand.thumbsup.fill" : "hand.thumbsup"
                                    )
                                    .font(.caption)
                                    .foregroundStyle(comment.selfVote == .like ? Color.accentColor : .secondary)
                                }
                                .buttonStyle(.plain)

                                Button {
                                    Task { await toggleVote(comment, vote: .dislike) }
                                } label: {
                                    Image(systemName: comment.selfVote == .dislike ? "hand.thumbsdown.fill" : "hand.thumbsdown")
                                        .font(.caption)
                                        .foregroundStyle(comment.selfVote == .dislike ? Color.accentColor : .secondary)
                                }
                                .buttonStyle(.plain)
                            }

                            RichTextView(bbcode: comment.contentBbcode)

                            HStack(spacing: 16) {
                                Button {
                                    onOpenThread(comment.id)
                                } label: {
                                    Label("\(comment.replyCount) 条回复", systemImage: "bubble.right")
                                        .font(.caption)
                                }
                                Menu {
                                    ForEach(AniCommentReportReason.allCases, id: \.self) { reason in
                                        Button(reportReasonTitle(reason)) {
                                            Task { await reportComment(comment, reason: reason) }
                                        }
                                    }
                                } label: {
                                    Label("举报", systemImage: "exclamationmark.bubble")
                                        .font(.caption)
                                }
                                if comment.canDelete {
                                    Button(role: .destructive) {
                                        Task { await deleteComment(comment.id) }
                                    } label: {
                                        Label("删除", systemImage: "trash")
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
                title: "发表评论",
                onSubmit: { text in
                    _ = try await container.api.episodes.createEpisodeComment(
                        episodeId: Int64(episodeID),
                        aniCreateEpisodeCommentRequest: AniCreateEpisodeCommentRequest(contentBbcode: text)
                    )
                    await load()
                },
                onCancel: { showComposer = false }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .alert(
            "举报反馈",
            isPresented: Binding(
                get: { reportFeedback != nil },
                set: { if !$0 { reportFeedback = nil } }
            )
        ) {
            Button("确定", role: .cancel) { reportFeedback = nil }
        } message: {
            Text(reportFeedback ?? "")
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

    private func toggleVote(_ comment: AniEpisodeComment, vote: AniCommentVoteValue) async {
        if comment.selfVote == vote {
            _ = try? await container.api.episodes.removeEpisodeCommentVote(
                episodeId: Int64(episodeID),
                commentId: comment.id
            )
        } else {
            _ = try? await container.api.episodes.voteEpisodeComment(
                episodeId: Int64(episodeID),
                commentId: comment.id,
                vote: vote
            )
        }
        await load()
    }

    private func reportComment(_ comment: AniEpisodeComment, reason: AniCommentReportReason) async {
        do {
            _ = try await container.api.comments.createCommentReport(
                aniCreateCommentReportRequest: AniCreateCommentReportRequest(
                    targetType: .episodeComment,
                    targetId: comment.id,
                    reason: reason,
                    commentAuthorId: comment.author?.id,
                    detail: nil,
                    contentSnapshot: comment.contentBbcode,
                    subjectId: nil,
                    episodeId: Int64(episodeID)
                )
            )
            reportFeedback = "已提交举报，感谢您的反馈。"
        } catch {
            reportFeedback = error.localizedDescription
        }
    }

    private func deleteComment(_ id: String) async {
        _ = try? await container.api.episodes.deleteEpisodeComment(episodeId: Int64(episodeID), commentId: id)
        await load()
    }
}

private func reportReasonTitle(_ reason: AniCommentReportReason) -> String {
    switch reason {
    case .spam: "垃圾广告"
    case .harassment: "骚扰辱骂"
    case .spoiler: "剧透内容"
    case .nsfw: "NSFW"
    case .illegal: "违法违规"
    case .other: "其他"
    }
}

/// Comments list for person (staff / voice actor) and character detail screens.
public struct EntityCommentsView: View {
    private let target: EntityCommentTarget
    private let container: AppContainer
    private let onOpenThread: ((_ commentID: String) -> Void)?

    @State private var comments: [AniPersonComment] = []
    @State private var isLoading = false
    @State private var errorMessage: String?
    @State private var showComposer = false
    @State private var presentedThreadCommentID: String?
    @State private var reportFeedback: String?

    public init(
        target: EntityCommentTarget,
        container: AppContainer,
        onOpenThread: ((_ commentID: String) -> Void)? = nil
    ) {
        self.target = target
        self.container = container
        self.onOpenThread = onOpenThread
    }

    private var threadTarget: CommentThreadTarget {
        switch target {
        case .person(let personID): .person(personId: personID)
        case .character(let characterID): .character(characterId: characterID)
        }
    }

    private var reportTargetType: AniCommentReportTargetType {
        switch target {
        case .person: .personComment
        case .character: .characterComment
        }
    }

    public var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("评论（\(comments.count)）")
                    .font(.headline)
                Spacer()
                Button {
                    showComposer = true
                } label: {
                    Label("写评论", systemImage: "square.and.pencil")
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
                ContentUnavailableView("暂无评论", systemImage: "bubble.left")
            } else {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(comments, id: \.id) { comment in
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 8) {
                                AniAsyncImage(urlString: comment.author?.avatarUrl)
                                    .frame(width: 28, height: 28)
                                    .clipShape(Circle())
                                Text(comment.author?.nickname ?? "用户")
                                    .font(.subheadline.bold())
                                Spacer()
                                Label("\(comment.likeCount)", systemImage: "hand.thumbsup")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }

                            RichTextView(bbcode: comment.contentBbcode)

                            HStack(spacing: 16) {
                                Button {
                                    if let onOpenThread {
                                        onOpenThread(comment.id)
                                    } else {
                                        presentedThreadCommentID = comment.id
                                    }
                                } label: {
                                    Label("\(comment.replyCount) 条回复", systemImage: "bubble.right")
                                        .font(.caption)
                                }
                                Menu {
                                    ForEach(AniCommentReportReason.allCases, id: \.self) { reason in
                                        Button(reportReasonTitle(reason)) {
                                            Task { await reportComment(comment, reason: reason) }
                                        }
                                    }
                                } label: {
                                    Label("举报", systemImage: "exclamationmark.bubble")
                                        .font(.caption)
                                }
                                if comment.canDelete {
                                    Button(role: .destructive) {
                                        Task { await deleteComment(comment.id) }
                                    } label: {
                                        Label("删除", systemImage: "trash")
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
                title: "发表评论",
                onSubmit: { text in
                    switch target {
                    case .person(let personID):
                        _ = try await container.api.persons.createPersonComment(
                            personId: Int64(personID),
                            aniCreatePersonCommentRequest: AniCreatePersonCommentRequest(contentBbcode: text)
                        )
                    case .character(let characterID):
                        _ = try await container.api.characters.createCharacterComment(
                            characterId: Int64(characterID),
                            aniCreateCharacterCommentRequest: AniCreateCharacterCommentRequest(contentBbcode: text)
                        )
                    }
                    await load()
                },
                onCancel: { showComposer = false }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .sheet(item: Binding(
            get: { presentedThreadCommentID.map(IdentifiableCommentID.init(id:)) },
            set: { presentedThreadCommentID = $0?.id }
        )) { item in
            NavigationStack {
                CommentThreadView(
                    target: threadTarget,
                    commentID: item.id,
                    container: container
                )
            }
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .alert(
            "举报反馈",
            isPresented: Binding(
                get: { reportFeedback != nil },
                set: { if !$0 { reportFeedback = nil } }
            )
        ) {
            Button("确定", role: .cancel) { reportFeedback = nil }
        } message: {
            Text(reportFeedback ?? "")
        }
        .task(id: target) {
            await load()
        }
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let response: AniPersonCommentsResponse
            switch target {
            case .person(let personID):
                response = try await container.api.persons.listPersonComments(
                    personId: Int64(personID),
                    offset: 0,
                    limit: 30,
                    includeBangumi: true
                )
            case .character(let characterID):
                response = try await container.api.characters.listCharacterComments(
                    characterId: Int64(characterID),
                    offset: 0,
                    limit: 30,
                    includeBangumi: true
                )
            }
            comments = response.items
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func reportComment(_ comment: AniPersonComment, reason: AniCommentReportReason) async {
        do {
            _ = try await container.api.comments.createCommentReport(
                aniCreateCommentReportRequest: AniCreateCommentReportRequest(
                    targetType: reportTargetType,
                    targetId: comment.id,
                    reason: reason,
                    commentAuthorId: comment.author?.id,
                    detail: nil,
                    contentSnapshot: comment.contentBbcode,
                    subjectId: nil,
                    episodeId: nil
                )
            )
            reportFeedback = "已提交举报，感谢您的反馈。"
        } catch {
            reportFeedback = error.localizedDescription
        }
    }

    private func deleteComment(_ id: String) async {
        switch target {
        case .person(let personID):
            _ = try? await container.api.persons.deletePersonComment(personId: Int64(personID), commentId: id)
        case .character(let characterID):
            _ = try? await container.api.characters.deleteCharacterComment(characterId: Int64(characterID), commentId: id)
        }
        await load()
    }
}

private struct IdentifiableCommentID: Identifiable {
    let id: String
}

private struct ThreadCommentItem: Identifiable, Sendable {
    let id: String
    let authorNickname: String
    let authorAvatarURL: String?
    let contentBbcode: String

    init(_ comment: AniEpisodeComment) {
        self.id = comment.id
        self.authorNickname = comment.author?.nickname ?? "用户"
        self.authorAvatarURL = comment.author?.avatarUrl
        self.contentBbcode = comment.contentBbcode
    }

    init(_ reply: AniEpisodeCommentReply) {
        self.id = reply.id
        self.authorNickname = reply.author?.nickname ?? "用户"
        self.authorAvatarURL = reply.author?.avatarUrl
        self.contentBbcode = reply.contentBbcode
    }

    init(_ comment: AniPersonComment) {
        self.id = comment.id
        self.authorNickname = comment.author?.nickname ?? "用户"
        self.authorAvatarURL = comment.author?.avatarUrl
        self.contentBbcode = comment.contentBbcode
    }

    init(_ reply: AniPersonCommentReply) {
        self.id = reply.id
        self.authorNickname = reply.author?.nickname ?? "用户"
        self.authorAvatarURL = reply.author?.avatarUrl
        self.contentBbcode = reply.contentBbcode
    }
}

/// Standalone comment thread screen (`NavRoutes.CommentThread`).
public struct CommentThreadView: View {
    private let target: CommentThreadTarget
    private let commentID: String
    private let focusReplyID: String?
    private let container: AppContainer

    @State private var rootComment: ThreadCommentItem?
    @State private var replies: [ThreadCommentItem] = []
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
                Section("原评论") {
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            AniAsyncImage(urlString: rootComment.authorAvatarURL)
                                .frame(width: 24, height: 24)
                                .clipShape(Circle())
                            Text(rootComment.authorNickname)
                                .font(.headline)
                        }
                        RichTextView(bbcode: rootComment.contentBbcode)
                    }
                }
            }

            Section("回复（\(replies.count)）") {
                ForEach(replies) { reply in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 8) {
                            AniAsyncImage(urlString: reply.authorAvatarURL)
                                .frame(width: 22, height: 22)
                                .clipShape(Circle())
                            Text(reply.authorNickname)
                                .font(.subheadline.bold())
                        }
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
        .navigationTitle("评论详情")
        .toolbar {
            ToolbarItem(placement: .automatic) {
                Button {
                    showReplyComposer = true
                } label: {
                    Label("回复", systemImage: "arrowshape.turn.up.left")
                }
            }
        }
        .sheet(isPresented: $showReplyComposer) {
            BBCodeCommentComposerSheet(
                title: "回复",
                onSubmit: { text in
                    switch target {
                    case .episode(_, let episodeID):
                        _ = try await container.api.episodes.createEpisodeReply(
                            episodeId: Int64(episodeID),
                            commentId: commentID,
                            aniCreateEpisodeReplyRequest: AniCreateEpisodeReplyRequest(contentBbcode: text)
                        )
                    case .person(let personID):
                        _ = try await container.api.persons.createPersonReply(
                            personId: Int64(personID),
                            commentId: commentID,
                            aniCreatePersonReplyRequest: AniCreatePersonReplyRequest(contentBbcode: text)
                        )
                    case .character(let characterID):
                        _ = try await container.api.characters.createCharacterReply(
                            characterId: Int64(characterID),
                            commentId: commentID,
                            aniCreateCharacterReplyRequest: AniCreateCharacterReplyRequest(contentBbcode: text)
                        )
                    }
                    await load()
                },
                onCancel: { showReplyComposer = false }
            )
            .presentationDetents([.medium, .large])
            .presentationDragIndicator(.visible)
        }
        .task(id: commentID) {
            await load()
        }
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            switch target {
            case .episode(_, let episodeID):
                async let rootTask = container.api.episodes.getEpisodeComment(
                    episodeId: Int64(episodeID),
                    commentId: commentID
                )
                async let repliesTask = container.api.episodes.listEpisodeCommentReplies(
                    episodeId: Int64(episodeID),
                    commentId: commentID,
                    limit: 50
                )
                rootComment = ThreadCommentItem(try await rootTask)
                replies = ((try? await repliesTask)?.items ?? []).map(ThreadCommentItem.init)
            case .person(let personID):
                async let rootTask = container.api.persons.getPersonComment(
                    personId: Int64(personID),
                    commentId: commentID
                )
                async let repliesTask = container.api.persons.listPersonCommentReplies(
                    personId: Int64(personID),
                    commentId: commentID,
                    limit: 50
                )
                rootComment = ThreadCommentItem(try await rootTask)
                replies = ((try? await repliesTask)?.items ?? []).map(ThreadCommentItem.init)
            case .character(let characterID):
                async let rootTask = container.api.characters.getCharacterComment(
                    characterId: Int64(characterID),
                    commentId: commentID
                )
                async let repliesTask = container.api.characters.listCharacterCommentReplies(
                    characterId: Int64(characterID),
                    commentId: commentID,
                    limit: 50
                )
                rootComment = ThreadCommentItem(try await rootTask)
                replies = ((try? await repliesTask)?.items ?? []).map(ThreadCommentItem.init)
            }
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
                Section("评分") {
                    Stepper("评分：\(score) / 10", value: $score, in: 1...10)
                }
                Section("短评") {
                    TextEditor(text: $comment)
                        .frame(minHeight: 120)
                }
                Section {
                    Toggle("仅自己可见", isOn: $isPrivate)
                }
            }
            .navigationTitle("评价番剧")
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("取消", action: onCancel)
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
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
