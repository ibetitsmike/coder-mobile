import Foundation

/// `InboxNotification` (`site/src/api/typesGenerated.ts`,
/// `codersdk/inboxnotification.go`): one entry of the notification inbox.
public struct InboxNotification: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var userID: String
    public var templateID: String
    @NullAsEmpty public var targets: [String]
    public var title: String
    public var content: String
    /// An icon URL, or one of the `DEFAULT_ICON_*` fallbacks.
    public var icon: String
    @NullAsEmpty public var actions: [InboxNotificationAction]
    public var readAt: Timestamp?
    public var createdAt: Timestamp

    public init(
        id: String,
        userID: String = "",
        templateID: String,
        targets: [String],
        title: String,
        content: String,
        icon: String = "",
        actions: [InboxNotificationAction] = [],
        readAt: Timestamp?,
        createdAt: Timestamp
    ) {
        self.id = id
        self.userID = userID
        self.templateID = templateID
        self.targets = targets
        self.title = title
        self.content = content
        self.icon = icon
        self.actions = actions
        self.readAt = readAt
        self.createdAt = createdAt
    }

    public var isRead: Bool { readAt != nil }

    enum CodingKeys: String, CodingKey {
        case id
        case userID = "user_id"
        case templateID = "template_id"
        case targets
        case title
        case content
        case icon
        case actions
        case readAt = "read_at"
        case createdAt = "created_at"
    }

    /// `InboxNotificationFallbackIcon*` (`codersdk/inboxnotification.go:12-17`).
    public static let fallbackIconWorkspace = "DEFAULT_ICON_WORKSPACE"
    public static let fallbackIconAccount = "DEFAULT_ICON_ACCOUNT"
    public static let fallbackIconTemplate = "DEFAULT_ICON_TEMPLATE"
    public static let fallbackIconOther = "DEFAULT_ICON_OTHER"
}

/// `InboxNotificationAction` (`codersdk/inboxnotification.go`): a labelled
/// link, absolute or a path on the deployment.
public struct InboxNotificationAction: Codable, Hashable, Sendable {
    public var label: String
    public var url: String

    public init(label: String, url: String) {
        self.label = label
        self.url = url
    }
}

/// `ListInboxNotificationsResponse` (`site/src/api/typesGenerated.ts`,
/// `codersdk/inboxnotification.go`), from `GET /api/v2/notifications/inbox`.
public struct ListInboxNotificationsResponse: Codable, Hashable, Sendable {
    public var notifications: [InboxNotification]
    public var unreadCount: Int

    public init(notifications: [InboxNotification], unreadCount: Int = 0) {
        self.notifications = notifications
        self.unreadCount = unreadCount
    }

    enum CodingKeys: String, CodingKey {
        case notifications
        case unreadCount = "unread_count"
    }
}

/// `GetInboxNotificationResponse` (`site/src/api/typesGenerated.ts`,
/// `codersdk/inboxnotification.go`), the frame of the inbox watch WebSocket.
public struct GetInboxNotificationResponse: Codable, Hashable, Sendable {
    public var notification: InboxNotification
    public var unreadCount: Int

    public init(notification: InboxNotification, unreadCount: Int = 0) {
        self.notification = notification
        self.unreadCount = unreadCount
    }

    enum CodingKeys: String, CodingKey {
        case notification
        case unreadCount = "unread_count"
    }
}

/// `UpdateInboxNotificationReadStatusRequest` (`codersdk/inboxnotification.go`).
public struct UpdateInboxNotificationReadStatusRequest: Codable, Hashable, Sendable {
    public var isRead: Bool

    public init(isRead: Bool) {
        self.isRead = isRead
    }

    enum CodingKeys: String, CodingKey {
        case isRead = "is_read"
    }
}

/// `UpdateInboxNotificationReadStatusResponse` (`codersdk/inboxnotification.go`).
public typealias UpdateInboxNotificationReadStatusResponse = GetInboxNotificationResponse
