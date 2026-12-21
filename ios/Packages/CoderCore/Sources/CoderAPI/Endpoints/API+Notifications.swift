import CoderModels
import Foundation

extension API {
    /// `getInboxNotifications` (`api.ts:3075-3084`),
    /// `GET /api/v2/notifications/inbox`.
    ///
    /// The server accepts only `targets`, `templates`, `read_status` and
    /// `starting_before`, and rejects any other parameter, so there is no
    /// limit parameter here.
    public static func getInboxNotifications(
        templates: [String] = [],
        readStatus: String? = nil,
        startingBefore: String? = nil
    ) -> APIRequest<ListInboxNotificationsResponse> {
        var params = SearchParams()
        if !templates.isEmpty {
            params.add("templates", templates.joined(separator: ","))
        }
        params.add("read_status", readStatus)
        params.add("starting_before", startingBefore)
        return APIRequest(method: .get, path: "/api/v2/notifications/inbox", query: params.items)
    }

    /// `watchInboxNotifications` (`api.ts:121-132`),
    /// `GET /api/v2/notifications/inbox/watch`: a WebSocket whose frames are
    /// `GetInboxNotificationResponse`. `format` is "plaintext" or "markdown"
    /// (`coderd/inboxnotifications.go:118-121`).
    public static func watchInboxNotifications(
        templates: [String] = [],
        readStatus: String? = nil,
        format: String? = nil
    ) -> APIRequest<EmptyResponse> {
        var params = SearchParams()
        if !templates.isEmpty {
            params.add("templates", templates.joined(separator: ","))
        }
        params.add("read_status", readStatus)
        params.add("format", format)
        return APIRequest(method: .get, path: "/api/v2/notifications/inbox/watch", query: params.items, decoding: .empty)
    }

    /// `updateInboxNotificationReadStatus` (`api.ts:3086-3094`),
    /// `PUT /api/v2/notifications/inbox/{id}/read-status`. The server also
    /// takes `is_read: false` (`coderd/inboxnotifications.go:427`).
    public static func updateInboxNotificationReadStatus(
        id: String,
        isRead: Bool
    ) -> APIRequest<UpdateInboxNotificationReadStatusResponse> {
        APIRequest.json(
            .put,
            "/api/v2/notifications/inbox/\(id)/read-status",
            body: UpdateInboxNotificationReadStatusRequest(isRead: isRead)
        )
    }

    /// `markAllInboxNotificationsAsRead` (`api.ts:3096-3100`),
    /// `PUT /api/v2/notifications/inbox/mark-all-as-read`: 204.
    public static func markAllInboxNotificationsAsRead() -> APIRequest<EmptyResponse> {
        APIRequest(method: .put, path: "/api/v2/notifications/inbox/mark-all-as-read", decoding: .empty)
    }
}
extension API {
    /// Optional APNs support: `POST /api/v2/chats/fork/push/apns`: 204. A
    /// deployment without the experiment answers 403, one without an APNs
    /// key 404.
    public static func registerChatAPNsDevice(_ request: RegisterChatAPNsDeviceRequest) -> APIRequest<EmptyResponse> {
        APIRequest.json(.post, chatAPNsDevicesPath, body: request, decoding: .empty)
    }

    /// Optional APNs support: `DELETE /api/v2/chats/fork/push/apns`: 204, also when the
    /// device is not registered.
    public static func deleteChatAPNsDevice(_ request: ChatAPNsDeviceRequest) -> APIRequest<EmptyResponse> {
        APIRequest.json(.delete, chatAPNsDevicesPath, body: request, decoding: .empty)
    }

    /// Optional APNs support: `POST /api/v2/chats/fork/push/apns/test`: 204 when APNs
    /// took the push, 502 with APNs's answer when it did not.
    public static func testChatAPNsDevice(_ request: ChatAPNsDeviceRequest) -> APIRequest<EmptyResponse> {
        APIRequest.json(.post, chatAPNsDevicesPath + "/test", body: request, decoding: .empty)
    }

    private static let chatAPNsDevicesPath = "/api/v2/chats/fork/push/apns"
}
