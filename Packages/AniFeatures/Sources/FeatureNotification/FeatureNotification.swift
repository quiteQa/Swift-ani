import AniAPI
import AniCore
import AniDesignSystem
import AniDomain
import SwiftUI

/// Notification inbox supporting Interaction and System categories (`NavRoutes.Notifications`).
public struct NotificationCenterView: View {
    private let container: AppContainer
    private let onOpenAnnouncements: () -> Void
    private let onOpenSettings: () -> Void
    private let onOpenTarget: ((AniNotificationTarget) -> Void)?

    @State private var selectedCategory = "interaction"
    @State private var notifications: [AniNotification] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    public init(
        container: AppContainer,
        onOpenAnnouncements: @escaping () -> Void = {},
        onOpenSettings: @escaping () -> Void = {},
        onOpenTarget: ((AniNotificationTarget) -> Void)? = nil
    ) {
        self.container = container
        self.onOpenAnnouncements = onOpenAnnouncements
        self.onOpenSettings = onOpenSettings
        self.onOpenTarget = onOpenTarget
    }

    private var filteredNotifications: [AniNotification] {
        let settings = container.appSettingsState.snapshot.notification
        return notifications.filter { item in
            let typeLower = item.type.lowercased()
            let categoryLower = item.category.lowercased()
            if item.commentReply != nil || typeLower.contains("reply") || typeLower.contains("comment") {
                return settings.enableCommentReplies
            }
            if item.reportResult != nil || typeLower.contains("report") {
                return settings.enableReportResults
            }
            if item.accountSecurity != nil || typeLower.contains("security") || typeLower.contains("account") {
                return settings.enableAccountSecurity
            }
            if item.system != nil || typeLower.contains("announcement") || categoryLower.contains("announcement") {
                return settings.enableAnnouncements
            }
            return true
        }
    }

    public var body: some View {
        VStack(spacing: 0) {
            Picker("Category", selection: $selectedCategory) {
                Text("Interactions").tag("interaction")
                Text("System").tag("system")
            }
            .pickerStyle(.segmented)
            .padding()

            List {
                ForEach(filteredNotifications, id: \.id) { item in
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            if !item.read {
                                Circle()
                                    .fill(Color.accentColor)
                                    .frame(width: 8, height: 8)
                            }
                            Text(item.title)
                                .font(.headline)
                            Spacer()
                        }
                        if let body = item.body, !body.isEmpty {
                            Text(body)
                                .font(.subheadline)
                                .foregroundStyle(.secondary)
                        }
                    }
                    .padding(.vertical, 4)
                    .contentShape(Rectangle())
                    .onTapGesture {
                        Task { await markRead(item.id) }
                        if let target = item.target {
                            onOpenTarget?(target)
                        }
                    }
                }
            }
            .overlay {
                if isLoading && notifications.isEmpty {
                    ProgressView()
                } else if let errorMessage, notifications.isEmpty {
                    LoadErrorCardView(message: errorMessage) { Task { await load() } }
                } else if filteredNotifications.isEmpty {
                    ContentUnavailableView("No Notifications", systemImage: "bell.slash")
                }
            }
            .refreshable { await load() }
        }
        .navigationTitle(AniL10n.string(forKey: "notification_title", fallback: "Notifications"))
        .toolbar {
            ToolbarItemGroup(placement: .automatic) {
                Button(action: onOpenAnnouncements) {
                    Image(systemName: "megaphone")
                }
                Button {
                    Task { await markAllRead() }
                } label: {
                    Image(systemName: "checkmark.circle")
                }
                Button(action: onOpenSettings) {
                    Image(systemName: "gearshape")
                }
            }
        }
        .task(id: selectedCategory) {
            await load()
        }
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let page = try await container.api.notifications.listNotifications(
                category: selectedCategory,
                limit: 40
            )
            notifications = page.items
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    private func markRead(_ id: String) async {
        _ = try? await container.api.notifications.markNotificationsRead(
            aniMarkNotificationsReadRequest: AniMarkNotificationsReadRequest(ids: [id])
        )
        await load()
        await container.notificationBadgeManager.refresh()
    }

    private func markAllRead() async {
        _ = try? await container.api.notifications.markAllNotificationsRead(
            aniMarkAllNotificationsReadRequest: AniMarkAllNotificationsReadRequest(
                category: selectedCategory,
                excludeTypes: nil,
                beforeMillis: nil
            )
        )
        await load()
        await container.notificationBadgeManager.refresh()
    }
}

/// System announcements feed (`NavRoutes.Announcements`).
public struct AnnouncementsView: View {
    private let container: AppContainer
    @State private var announcements: [AniAnnouncement] = []
    @State private var isLoading = false
    @State private var errorMessage: String?

    public init(container: AppContainer) {
        self.container = container
    }

    public var body: some View {
        List(announcements, id: \.id) { item in
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    if item.pinned {
                        Image(systemName: "pin.fill")
                            .foregroundStyle(Color.accentColor)
                    }
                    Text(item.title)
                        .font(.headline)
                }
                Text(item.body)
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                if let link = item.linkUrl, let url = URL(string: link) {
                    Link("Open Link", destination: url)
                        .font(.caption.bold())
                }
            }
            .padding(.vertical, 4)
        }
        .overlay {
            if isLoading && announcements.isEmpty {
                ProgressView()
            } else if let errorMessage, announcements.isEmpty {
                LoadErrorCardView(message: errorMessage) { Task { await load() } }
            } else if announcements.isEmpty {
                ContentUnavailableView("No Announcements", systemImage: "megaphone")
            }
        }
        .navigationTitle(AniL10n.string(forKey: "notification_group_notice", fallback: "Announcements"))
        .task {
            await load()
        }
    }

    private func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let page = try await container.api.announcements.listAnnouncements(limit: 30)
            announcements = page.items
            _ = try? await container.api.announcements.markAllAnnouncementsRead(aniMarkAllAnnouncementsReadRequest: nil)
            await container.notificationBadgeManager.refresh()
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}
