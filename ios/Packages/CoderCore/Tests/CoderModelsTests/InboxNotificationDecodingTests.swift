import Foundation
import Testing
@testable import CoderModels

@Suite("Inbox notification decoding")
struct InboxNotificationDecodingTests {
    @Test("list response decodes a notification with a null read_at and one action")
    func listResponse() throws {
        let payload = """
        {
          "notifications": [
            {
              "id": "0f0e1d2c-0000-4000-8000-000000000001",
              "user_id": "0f0e1d2c-0000-4000-8000-000000000002",
              "template_id": "0f0e1d2c-0000-4000-8000-000000000003",
              "targets": ["0f0e1d2c-0000-4000-8000-000000000004"],
              "title": "Workspace built",
              "content": "coder-dev finished its build",
              "icon": "/icon/workspace.svg",
              "actions": [
                {"label": "Open workspace", "url": "/workspaces/coder-dev"}
              ],
              "read_at": null,
              "created_at": "2026-02-03T04:05:06Z"
            }
          ],
          "unread_count": 1
        }
        """
        let response = try WireJSON.decoder.decode(ListInboxNotificationsResponse.self, from: Data(payload.utf8))
        let notification = try #require(response.notifications.first)
        #expect(notification.id == "0f0e1d2c-0000-4000-8000-000000000001")
        #expect(notification.templateID == "0f0e1d2c-0000-4000-8000-000000000003")
        #expect(notification.targets == ["0f0e1d2c-0000-4000-8000-000000000004"])
        #expect(notification.title == "Workspace built")
        #expect(notification.content == "coder-dev finished its build")
        #expect(notification.readAt == nil)
        #expect(notification.userID == "0f0e1d2c-0000-4000-8000-000000000002")
        #expect(notification.icon == "/icon/workspace.svg")
        #expect(notification.actions == [InboxNotificationAction(label: "Open workspace", url: "/workspaces/coder-dev")])
        #expect(response.unreadCount == 1)
    }

    @Test("watch frame decodes a read notification, its actions and the unread count")
    func watchFrame() throws {
        let payload = """
        {
          "notification": {
            "id": "0f0e1d2c-0000-4000-8000-000000000011",
            "user_id": "0f0e1d2c-0000-4000-8000-000000000002",
            "template_id": "0f0e1d2c-0000-4000-8000-000000000003",
            "targets": [],
            "title": "Agents approved",
            "content": "2 pull requests are ready",
            "icon": "/icon/pr.svg",
            "actions": [
              {"label": "Open", "url": "/prs"},
              {"label": "Dismiss", "url": "/prs/dismiss"}
            ],
            "read_at": "2026-02-03T04:05:06Z",
            "created_at": "2026-02-02T04:05:06Z"
          },
          "unread_count": 0
        }
        """
        let response = try WireJSON.decoder.decode(GetInboxNotificationResponse.self, from: Data(payload.utf8))
        #expect(response.notification.id == "0f0e1d2c-0000-4000-8000-000000000011")
        #expect(response.notification.readAt != nil)
        #expect(response.notification.actions.map(\.label) == ["Open", "Dismiss"])
        #expect(response.unreadCount == 0)
    }

    @Test("null targets and actions decode as empty, as Go sends nil slices")
    func nullSlices() throws {
        let payload = """
        {
          "id": "0f0e1d2c-0000-4000-8000-000000000021",
          "user_id": "0f0e1d2c-0000-4000-8000-000000000002",
          "template_id": "39b1e189-c857-4b0c-877a-511144c18516",
          "targets": null,
          "title": "Agent update",
          "content": "Please review the plan",
          "icon": "DEFAULT_ICON_OTHER",
          "actions": null,
          "read_at": null,
          "created_at": "2026-02-03T04:05:06Z"
        }
        """
        let notification = try WireJSON.decoder.decode(InboxNotification.self, from: Data(payload.utf8))
        #expect(notification.targets.isEmpty)
        #expect(notification.actions.isEmpty)
    }
}
