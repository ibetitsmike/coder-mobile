import CoderAPI
import CoderModels
import Foundation
import Observation

/// The requests the inbox makes (`api.ts:3075-3100`).
public struct InboxService: Sendable {
    public var list: @Sendable (_ startingBefore: String?) async throws -> ListInboxNotificationsResponse
    public var setRead: @Sendable (_ id: String, _ isRead: Bool) async throws -> UpdateInboxNotificationReadStatusResponse
    public var markAllRead: @Sendable () async throws -> Void

    public init(
        list: @escaping @Sendable (String?) async throws -> ListInboxNotificationsResponse,
        setRead: @escaping @Sendable (String, Bool) async throws -> UpdateInboxNotificationReadStatusResponse,
        markAllRead: @escaping @Sendable () async throws -> Void
    ) {
        self.list = list
        self.setRead = setRead
        self.markAllRead = markAllRead
    }

    public static func live(client: APIClient) -> InboxService {
        InboxService(
            list: { try await client.send(API.getInboxNotifications(startingBefore: $0)) },
            setRead: { try await client.send(API.updateInboxNotificationReadStatus(id: $0, isRead: $1)) },
            markAllRead: { _ = try await client.send(API.markAllInboxNotificationsAsRead()) }
        )
    }
}

/// The notification inbox (`NotificationsInbox.tsx`): every inbox
/// notification of the user, read and unread, newest first, a page of 25 at
/// a time, with the unread count the badges show. Marking read or unread
/// shows at once and is undone when the server refuses it.
@MainActor
@Observable
public final class InboxModel {
    /// `NOTIFICATIONS_LIMIT` (`NotificationsInbox.tsx:13`), fixed by the server.
    public nonisolated static let pageSize = 25

    /// Nil until the first page loads.
    public private(set) var notifications: [InboxNotification]?
    public private(set) var unreadCount = 0
    public private(set) var isLoading = false
    /// The first page failed; the list shows it with Retry.
    public private(set) var loadError: (any Error)?
    public private(set) var isFetchingNextPage = false
    public private(set) var lastPageFailed = false
    /// The last page was full, so an older one may follow
    /// (`NotificationsInbox.tsx:167-169`).
    public private(set) var hasMore = false
    /// A mark that the server refused, shown above the list until dismissed.
    public var actionError: (any Error)?

    @ObservationIgnored private let service: InboxService
    @ObservationIgnored private let now: () -> Date

    public init(service: InboxService, now: @escaping () -> Date = Date.init) {
        self.service = service
        self.now = now
    }

    /// `UnreadBadge` (`UnreadBadge.tsx:3-5`): nil at 0, "99+" above 99.
    public var badgeLabel: String? {
        Self.badgeLabel(unreadCount)
    }

    public nonisolated static func badgeLabel(_ count: Int) -> String? {
        count <= 0 ? nil : count > 99 ? "99+" : String(count)
    }

    public var hasUnread: Bool {
        notifications?.contains { !$0.isRead } ?? false
    }

    /// Reads the newest page. Rows already loaded from older pages stay
    /// below it, so a refresh on return to the app keeps the scroll.
    public func refresh() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let page = try await service.list(nil)
            loadError = nil
            unreadCount = page.unreadCount
            let full = page.notifications.count >= Self.pageSize
            if let current = notifications, full, let oldest = page.notifications.last {
                let ids = Set(page.notifications.map(\.id))
                let older = current.filter { !ids.contains($0.id) && $0.createdAt < oldest.createdAt }
                notifications = page.notifications + older
                if older.isEmpty { hasMore = true }
            } else {
                notifications = page.notifications
                hasMore = full
            }
            lastPageFailed = false
        } catch {
            if notifications == nil { loadError = error }
        }
    }

    /// The page before the oldest row (`NotificationsInbox.tsx:91-114`).
    public func loadMore() async {
        guard hasMore, !isFetchingNextPage, let last = notifications?.last else { return }
        isFetchingNextPage = true
        defer { isFetchingNextPage = false }
        do {
            let page = try await service.list(last.id)
            let ids = Set(notifications?.map(\.id) ?? [])
            notifications = (notifications ?? []) + page.notifications.filter { !ids.contains($0.id) }
            unreadCount = page.unreadCount
            hasMore = page.notifications.count >= Self.pageSize
            lastPageFailed = false
        } catch {
            lastPageFailed = true
        }
    }

    /// A watch frame (`NotificationsInbox.tsx:63-89`): a new notification
    /// goes on top and the count is the server's.
    public func receive(_ frame: GetInboxNotificationResponse) {
        unreadCount = frame.unreadCount
        guard var list = notifications else { return }
        if let index = list.firstIndex(where: { $0.id == frame.notification.id }) {
            list[index] = frame.notification
        } else {
            list.insert(frame.notification, at: 0)
        }
        notifications = list
    }

    /// Marks one read or unread at once, then on the server. A refusal
    /// puts the row and the count back and shows the error.
    public func setRead(_ id: String, isRead: Bool) async {
        guard let index = notifications?.firstIndex(where: { $0.id == id }),
              let previous = notifications?[index], previous.isRead != isRead
        else { return }
        let delta = isRead ? -1 : 1
        update(id) { $0.readAt = isRead ? Timestamp(date: now()) : nil }
        unreadCount = max(0, unreadCount + delta)
        do {
            let response = try await service.setRead(id, isRead)
            update(id) { $0 = response.notification }
            unreadCount = response.unreadCount
        } catch {
            update(id) { $0.readAt = previous.readAt }
            unreadCount = max(0, unreadCount - delta)
            actionError = error
        }
    }

    /// "Mark all as read" (`NotificationsInbox.tsx:116-135`).
    public func markAllRead() async {
        let unread = (notifications ?? []).filter { !$0.isRead }
        let previousCount = unreadCount
        guard previousCount > 0 || !unread.isEmpty else { return }
        let readAt = Timestamp(date: now())
        for notification in unread { update(notification.id) { $0.readAt = readAt } }
        unreadCount = 0
        do {
            try await service.markAllRead()
        } catch {
            for notification in unread { update(notification.id) { $0.readAt = nil } }
            unreadCount = previousCount
            actionError = error
        }
    }

    private func update(_ id: String, _ change: (inout InboxNotification) -> Void) {
        guard let index = notifications?.firstIndex(where: { $0.id == id }) else { return }
        change(&notifications![index])
    }
}
