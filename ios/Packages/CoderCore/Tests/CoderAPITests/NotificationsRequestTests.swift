import Foundation
import Testing
@testable import CoderAPI
import CoderModels

@Suite("Inbox notification and APNs device request builders")
struct NotificationsRequestTests {
    let base = "https://coder.example.com"
    let templateA = "11111111-1111-4111-8111-111111111111"
    let templateB = "22222222-2222-4222-8222-222222222222"
    let before = "33333333-3333-4333-8333-333333333333"

    @Test("getInboxNotifications with no params gives a bare path")
    func listNoParams() {
        expectGolden(
            API.getInboxNotifications(),
            method: "GET",
            url: "\(base)/api/v2/notifications/inbox"
        )
    }

    @Test("getInboxNotifications sends templates, read_status and starting_before in order")
    func listAllParams() {
        expectGolden(
            API.getInboxNotifications(
                templates: [templateA, templateB],
                readStatus: "unread",
                startingBefore: before
            ),
            method: "GET",
            url: "\(base)/api/v2/notifications/inbox?templates=\(templateA)%2C\(templateB)&read_status=unread&starting_before=\(before)"
        )
    }

    @Test("watchInboxNotifications sends templates, read_status and format, and uses the empty decoding")
    func watch() {
        let request = API.watchInboxNotifications(templates: [templateA], readStatus: "unread", format: "plaintext")
        expectGolden(
            request,
            method: "GET",
            url: "\(base)/api/v2/notifications/inbox/watch?templates=\(templateA)&read_status=unread&format=plaintext"
        )
        #expect(request.decoding == .empty)
    }

    @Test("updateInboxNotificationReadStatus PUTs is_read to the notification's read-status")
    func updateInboxReadStatusPutsIsRead() {
        let id = "44444444-4444-4444-8444-444444444444"
        expectGolden(
            API.updateInboxNotificationReadStatus(id: id, isRead: true),
            method: "PUT",
            url: "\(base)/api/v2/notifications/inbox/\(id)/read-status",
            body: #"{"is_read":true}"#
        )
        expectGolden(
            API.updateInboxNotificationReadStatus(id: id, isRead: false),
            method: "PUT",
            url: "\(base)/api/v2/notifications/inbox/\(id)/read-status",
            body: #"{"is_read":false}"#
        )
    }

    @Test("markAllInboxNotificationsAsRead PUTs no body and expects 204")
    func markAllInboxAsReadPuts204() {
        let request = API.markAllInboxNotificationsAsRead()
        expectGolden(request, method: "PUT", url: "\(base)/api/v2/notifications/inbox/mark-all-as-read")
        #expect(request.decoding == .empty)
        #expect(request.body == nil)
    }

    @Test("The server's APNs device routes send codersdk's fields and expect no body")
    func apnsDevices() {
        let token = String(repeating: "a1b2c3d4e5f60718293a4b5c6d7e8f90", count: 2)
        let register = API.registerChatAPNsDevice(RegisterChatAPNsDeviceRequest(
            deviceToken: token, environment: .sandbox, finishedTurns: true, questions: false, agentErrors: true, sound: false
        ))
        expectGolden(
            register,
            method: "POST",
            url: "\(base)/api/v2/chats/fork/push/apns",
            body: """
            {"device_token":"\(token)","environment":"sandbox","finished_turns":true,"questions":false,"agent_errors":true,"sound":false}
            """
        )
        #expect(register.decoding == .empty)
        let delete = API.deleteChatAPNsDevice(ChatAPNsDeviceRequest(deviceToken: token))
        expectGolden(delete, method: "DELETE", url: "\(base)/api/v2/chats/fork/push/apns", body: #"{"device_token":"\#(token)"}"#)
        #expect(delete.decoding == .empty)
        let test = API.testChatAPNsDevice(ChatAPNsDeviceRequest(deviceToken: token))
        expectGolden(test, method: "POST", url: "\(base)/api/v2/chats/fork/push/apns/test", body: #"{"device_token":"\#(token)"}"#)
        #expect(test.decoding == .empty)
    }
}
