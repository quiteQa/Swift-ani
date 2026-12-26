import AniAPI
import Foundation

/// Tracks unread notification and announcement counts for the avatar badge indicator.
@MainActor
@Observable
public final class NotificationBadgeManager {
    public private(set) var unreadNotificationCount: Int = 0
    public private(set) var unreadAnnouncementCount: Int = 0
    public private(set) var latestAnnouncement: AniAnnouncement?

    private let api: AniAPIServices

    public init(api: AniAPIServices) {
        self.api = api
    }

    public var totalUnreadCount: Int {
        unreadNotificationCount + unreadAnnouncementCount
    }

    public var hasUnread: Bool {
        totalUnreadCount > 0
    }

    public func refresh() async {
        do {
            let summary = try await api.notifications.getNotificationUnreadSummary()
            unreadNotificationCount = summary.counts.reduce(0) { $0 + $1.count }
            unreadAnnouncementCount = summary.unreadAnnouncementCount
            latestAnnouncement = summary.latestAnnouncement
        } catch {
            // Keep previous badge counts on transient network failure.
        }
    }

    public func reset() {
        unreadNotificationCount = 0
        unreadAnnouncementCount = 0
        latestAnnouncement = nil
    }
}
